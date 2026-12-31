module Spree
  module Api
    module V3
      class ResourceController < BaseController
        include Spree::Api::V3::ParamsNormalizer

        # Must run before +set_resource+: +scope+'s +accessible_by+ depends on
        # the post-authentication +current_ability+.
        before_action :authenticate_request!
        replay_idempotent_requests_after_authentication
        before_action :set_parent
        before_action :set_resource, only: [:show, :update, :destroy]

        # GET /api/v3/resource
        def index
          @collection = collection

          # Apply HTTP caching for guests
          return unless cache_collection(@collection)

          render json: {
            data: serialize_collection(@collection),
            meta: collection_meta(@collection)
          }
        end

        # GET /api/v3/resource/:id
        def show
          # Apply HTTP caching for guests
          return unless cache_resource(@resource)

          render json: serialize_resource(@resource)
        end

        # POST /api/v3/resource
        #
        # A controller whose resource is written through a workflow declares it
        # with `create_workflow` and gets this action unchanged — same
        # authorization, same rendering. Without one the record saves directly.
        def create
          @resource = build_resource
          authorize_resource!(@resource, :create)

          return save_and_render(@resource, status: :created) if create_workflow.nil?

          result = create_workflow.call(**create_workflow_arguments)

          if result.success?
            @resource = result.value
            render json: serialize_resource(@resource), status: :created
          else
            render_result_error(result)
          end
        end

        # PATCH /api/v3/resource/:id
        def update
          if update_workflow.nil?
            @resource.assign_attributes(permitted_params)
            return save_and_render(@resource)
          end

          result = update_workflow.call(**update_workflow_arguments)

          if result.success?
            @resource = result.value
            render json: serialize_resource(@resource)
          else
            render_result_error(result)
          end
        end

        # DELETE /api/v3/resource/:id
        # Domain rules like "redeemed gift cards cannot be deleted" live on
        # the model via `can_be_deleted?` and apply to all callers (JWT and
        # API key). When `can_be_deleted?` returns false we render 422
        # (resource state forbids the request) rather than 403, since the
        # caller is authorized — it's the resource's state that's blocking
        # the operation. Models that prefer CanCan-gated destroy can opt in
        # via their ability (e.g. `can :destroy, Spree::Order, &:can_be_deleted?`),
        # which raises before the controller hook fires and yields 403.
        def destroy
          if @resource.respond_to?(:can_be_deleted?) && !@resource.can_be_deleted?
            message = I18n.t('spree.api.cannot_delete', model: @resource.class.model_name.human)
            return render_error(
              code: ERROR_CODES[:validation_error],
              message: message,
              status: :unprocessable_content
            )
          end

          @resource.destroy!
          head :no_content
        rescue ActiveRecord::RecordNotDestroyed => e
          render_validation_error(e.record.errors.presence || e.message)
        end

        protected

        # Runs the block's assignments and saves the resource as one unit:
        # assigning a has_one (a calculator, say) on a saved record writes it
        # at once, so anything refused afterwards rolls that back too.
        #
        # @return [Boolean] whether the resource was saved
        def save_atomically
          model_class.transaction do
            yield
            @resource.save || raise(ActiveRecord::Rollback)
          end || false
        end

        def authenticate_request!
          raise NotImplementedError, "#{self.class} must implement authenticate_request!"
        end

        # No-op HTTP caching methods. Include Spree::Api::V3::HttpCaching
        # in specific controllers to enable HTTP caching for their actions.
        def cache_collection(_collection, **_options)
          true
        end

        def cache_resource(_resource, **_options)
          true
        end

        # Override in subclass to set parent resource (e.g., @wishlist, @order)
        # This runs before set_resource, allowing scope to use the parent
        def set_parent
          # No-op by default, override in nested resource controllers
        end

        # Sets the resource for show, update, destroy actions
        # Always uses scope to respect controller's custom scoping
        def set_resource
          @resource = find_resource
          authorize_resource!(@resource)
        end

        # Builds a new resource, using parent association when @parent is set
        # The workflow that writes this resource, or nil to save the record
        # directly. Declaring one is all a controller needs to do — `create`
        # and `update` keep their authorization and rendering.
        #
        # @return [#call, nil]
        def create_workflow
          nil
        end

        # @return [#call, nil]
        def update_workflow
          nil
        end

        # Keywords passed to `create_workflow`. The default suits a workflow
        # taking `store:` and `attributes:`; override for anything else.
        #
        # @return [Hash]
        def create_workflow_arguments
          { store: current_store, attributes: permitted_params }
        end

        # Keywords passed to `update_workflow`, keyed by the resource's own
        # name — `product:`, `price_list:` — which is how the workflows in
        # app/workflows name their subject. `element` rather than `singular`,
        # which would carry the `spree_` prefix.
        #
        # @return [Hash]
        def update_workflow_arguments
          { model_class.model_name.element.to_sym => @resource, attributes: permitted_params }
        end

        def save_and_render(resource, status: :ok)
          if resource.save
            render json: serialize_resource(resource), status: status
          else
            render_errors(resource.errors)
          end
        end

        # Builds the record a create writes, through its owner's association so
        # tenancy comes from where the record was built rather than from an
        # attribute assigned afterwards.
        #
        # A workflow-written resource gets the bare scoped record: the workflow
        # assigns the payload itself, and assigning it here would only be for
        # the authorization check — which reads the record's owner, not its
        # attributes — while raising on any bulk payload the model has no
        # setter for (`product_ids`, `variants`).
        def build_resource
          resource = resource_scope.new
          resource.assign_attributes(permitted_params) if create_workflow.nil?
          resource.created_by = creator_for(resource) if resource.respond_to?(:created_by_id)
          resource
        end

        # The actor to stamp on a new record, or nil when this model cannot
        # hold it. `created_by` is polymorphic on the order operations and
        # still admin-user-only elsewhere until 6.1, so a key-authenticated
        # create of a gift card records nobody rather than raising — the same
        # thing it recorded before keys became actors.
        def creator_for(resource)
          actor = current_actor
          return actor if actor.nil?

          association = resource.class.reflect_on_association(:created_by)
          return actor if association.nil? || association.polymorphic?

          actor.is_a?(association.klass) ? actor : nil
        end

        # The relation a new record is built on: a nested resource's parent
        # association, the store's own association for this model, or the
        # class itself for genuinely global data (countries, roles).
        #
        # @return [ActiveRecord::Relation, Class]
        def resource_scope
          return @parent.send(parent_association) if @parent.present?
          return model_class unless store_association

          current_store.public_send(store_association)
        end

        # The store association a new record of this model builds on, or nil
        # when there is none it can build through.
        #
        # Found by asking the reflections which association actually points at
        # this model rather than by inflecting its name, so a model whose
        # association is not the plural of its own name still resolves. Two
        # cases yield nil and build on the class instead, taking their tenancy
        # from the record they belong to: a doubly-nested has_many :through
        # (Store#prices, through variants through products) is readonly, and
        # genuinely global data (countries, roles) has no store association.
        #
        # @return [Symbol, nil]
        def store_association
          reflections = current_store.class.reflect_on_all_associations(:has_many).select do |reflection|
            !reflection.nested? && reflection.klass == model_class
          rescue NameError
            # A reflection naming a class this installation does not load.
            false
          end
          return reflections.first&.name if reflections.one?

          # More than one association reaches this model — a deprecated twin
          # such as `shipments` beside `fulfillments` — so the conventional
          # name decides which one a create belongs on.
          conventional = model_class.model_name.element.pluralize.to_sym
          reflections.find { |reflection| reflection.name == conventional }&.name
        end

        # Finds a single resource within scope using prefixed ID
        # Loaded through the lazy-preload relation, as the collection is, so
        # the serializer's walk over the record's children batches their
        # associations instead of querying once per child.
        def find_resource
          scope.preload_associations_lazily.find_by_prefix_id!(params[:id])
        end

        # Per-record authorization hook. A no-op in the shared base: the Store
        # API's resources are reachable only through owner-scoped queries, so
        # loading one already proves the caller may act on it. The Admin API
        # overrides this with a CanCanCan check.
        def authorize_resource!(resource = @resource, action = action_name.to_sym); end

        # Returns ransack-filtered, sorted and paginated collection
        # ar_lazy_preload handles automatic association preloading
        # @return [ActiveRecord::Relation]
        def collection
          return @collection if @collection.present?

          @search = scope.includes(collection_includes).
                    preload_associations_lazily.
                    ransack(ransack_params, auth_object: filter_audience)
          result = @search.result(distinct: collection_distinct?)
          result = result.with_translation_fallback_order if model_class.include?(Spree::TranslatableResource)
          pagy_options = { limit: limit, page: page }
          result = apply_collection_sort(result)
          result = select_distinct_order_columns(result)
          @pagy, @collection = pagy(result, **pagy_options)
          @collection
        end

        # A filter scope can make the list DISTINCT on its own (`in_collection`
        # and `in_categories` join and dedupe), even where the controller
        # turned DISTINCT off because its own scope orders by a joined row,
        # such as a membership list by its position. PostgreSQL refuses an
        # ORDER BY that the DISTINCT select list does not carry, so those
        # columns are selected too.
        #
        # The columns the controller's own scope orders by are carried only
        # where it turned DISTINCT off: that is the controller's word that its
        # join gives one row per record, so carrying the column adds no
        # duplicates. A sort the request adds is carried when it reaches one
        # record through each association (an order's customer). One on a
        # has-many column (a product's variants) is left alone.
        #
        # @param relation [ActiveRecord::Relation]
        # @return [ActiveRecord::Relation]
        def select_distinct_order_columns(relation)
          return relation unless relation.distinct_value

          joined = collection_distinct? ? [] : scope_order_columns
          joined |= @search.sorts.select { |sort| sort.valid? && model_class.ransack_path_to_one?(sort.name) }.map(&:attr)
          return relation if joined.empty?

          relation = relation.select(model_class.arel_table[Arel.star]) if relation.select_values.empty?
          relation.select(*joined.each_with_index.map { |attribute, index| attribute.as("distinct_order_#{index}") })
        end

        # @return [Array<Arel::Attributes::Attribute>] the joined columns the scope orders by
        def scope_order_columns
          scope.order_values.filter_map do |node|
            next unless node.is_a?(Arel::Nodes::Ordering)

            attribute = node.expr
            # A translated attribute is a subclass, handled by
            # TranslatableResource#with_translation_fallback_order.
            next unless attribute.instance_of?(Arel::Attributes::Attribute)
            next if attribute.relation.respond_to?(:name) && attribute.relation.name == model_class.table_name

            attribute
          end
        end

        # Who is filtering, as Ransack's auth object. Nil is the back office,
        # which may use every allowlisted attribute; the Store and Seller
        # branches name themselves so the models narrow what they may reach
        # (see Spree::RansackableAttributes). Covers sorting too.
        #
        # @return [Symbol, nil]
        def ransack_auth_object
          nil
        end

        # Who is filtering this request. The Admin API narrows it to what the
        # caller's permissions cover (see Admin::EmbedPermissions).
        #
        # @param _root [Class] the model the filter starts from
        # @return [Object, nil]
        def filter_audience(_root = model_class)
          ransack_auth_object
        end

        # Whether this endpoint's list filters through Ransack on
        # {#model_class}. An index that ignores `q`, or whose model depends on
        # the request, has no filter table to publish.
        #
        # @return [Boolean]
        def filterable?
          true
        end

        # Sort keys this endpoint accepts beyond the model's sortable
        # attributes, for a controller that sorts outside Ransack.
        #
        # @return [Array<String>]
        def additional_sort_fields
          []
        end

        # Whether this endpoint also filters and sorts on the store's
        # searchable custom fields (`cf_<namespace>_<key>`), which are store
        # data and so cannot be listed in the contract.
        #
        # @return [Boolean]
        def custom_field_filters?
          false
        end

        # Override in subclass to disable distinct (e.g., for custom sorting with computed columns)
        # @return [Boolean] whether to apply distinct to the collection
        def collection_distinct?
          true
        end

        # Override in subclass to apply custom sorting
        def apply_collection_sort(collection)
          collection
        end

        # Override in subclass to specify collection includes
        # @return [Array<Symbol>] the includes to apply to the collection
        def collection_includes
          []
        end

        # Ransack query parameters with sort translation.
        # Translates `-field` notation (JSON:API standard) to Ransack `s` format.
        # e.g., sort=-price,name → s=['price desc', 'name asc']
        # Also decodes Stripe-style prefixed IDs found in keys like `*_id_eq`,
        # `*_id_in`, `*_id_not_eq`, etc. so SPA filters can pass prefixed IDs.
        def ransack_params
          # A `q` sent as anything but a hash (`q=foo`) filters nothing.
          q = params[:q]
          rp = q.respond_to?(:to_unsafe_h) ? q.to_unsafe_h : {}
          rp = decode_prefixed_id_predicates(rp)
          rp = decode_api_type_predicates(rp)
          sort_value = sort_param

          if sort_value.present?
            rp = rp.dup unless rp.is_a?(Hash)
            rp['s'] = sort_value.split(',').map { |field|
              if field.start_with?('-')
                "#{field[1..]} desc"
              else
                "#{field} asc"
              end
            }
          end

          rp
        end

        def decode_prefixed_id_predicates(hash)
          return hash unless hash.is_a?(Hash)

          hash.each_with_object({}) do |(key, value), result|
            result[key] = if ransack_id_predicate?(key)
                            Array(value).map { |v| Spree::PrefixedId.prefixed_id?(v) ? Spree::PrefixedId.decode_prefixed_id(v) || v : v }.then { |arr|
                              value.is_a?(Array) ? arr : arr.first
                            }
                          elsif value.is_a?(Hash)
                            decode_prefixed_id_predicates(value)
                          else
                            value
                          end
          end
        end

        # Filters on a type column take the same shorthand responses carry
        # (`type_eq=orders`, `receivable_type_eq=purchase_order`), translated
        # here to the class name the column stores. Only the model's own STI
        # column and its polymorphic `*_type` columns are translated; any other
        # `*_type` attribute (`media_type`, `key_type`) is a plain value.
        RANSACK_TYPE_PREDICATE_RE = /\A(?<attribute>(?:\w+_)?type)_(?:eq|not_eq|in|not_in)\z/.freeze
        def decode_api_type_predicates(hash)
          return hash unless hash.is_a?(Hash)

          hash.each_with_object({}) do |(key, value), result|
            resolver = api_type_resolver(RANSACK_TYPE_PREDICATE_RE.match(key.to_s)&.[](:attribute))
            result[key] = if resolver
                            resolve_api_type_values(value, resolver)
                          elsif value.is_a?(Hash)
                            decode_api_type_predicates(value)
                          else
                            value
                          end
          end
        end

        # A scalar stays a scalar; a list — including the indexed form
        # (`type_in[0]=orders`) that arrives as a hash — becomes an array.
        def resolve_api_type_values(value, resolver)
          case value
          when Hash, Array then (value.is_a?(Hash) ? value.values : value).map { |entry| resolve_api_type_values(entry, resolver) }
          else resolver.call(value.to_s) || value
          end
        end

        # A `*type` column of {#model_class}, or of a model it reaches through
        # its associations (`payment_method_type`), as the filter tables publish.
        #
        # @param attribute [String, nil]
        # @return [Proc, nil] shorthand → stored class name
        def api_type_resolver(attribute, model = model_class, depth = 0)
          return if attribute.nil? || !model.respond_to?(:api_type_resolver)

          model.api_type_resolver(attribute) || begin
            return if depth >= Spree::Api::V3::FilterTable::MAX_DEPTH

            model.reflect_on_all_associations.each do |reflection|
              next if reflection.polymorphic? || !attribute.start_with?("#{reflection.name}_")

              resolver = api_type_resolver(attribute.delete_prefix("#{reflection.name}_"), reflection.klass, depth + 1)
              return resolver if resolver
            rescue NameError
              # A reflection naming a class this installation does not load.
              next
            end
            nil
          end
        end

        # Matches both prefixed-FK predicates (`product_id_in`, `tax_category_id_eq`)
        # and the bare-`id` predicates (`id_in`, `id_eq`) on the resource's
        # primary key. Without the bare-id branch, `q[id_in][]=prod_x` would
        # be passed to Ransack verbatim and never match any row.
        #
        # Requires a Ransack-predicate suffix (`_eq`, `_in`, ...) — bare
        # `_id`/`_ids` keys without a suffix are scope names, not predicates
        # (e.g. `with_option_value_ids` is a custom scope that handles its
        # own decoding). Decoding those would double-strip prefixes and
        # break downstream filter code.
        RANSACK_ID_PREDICATE_RE = /(?:\A|_)id(?:s)?_(?:eq|not_eq|in|not_in|lt|lteq|gt|gteq)\z/.freeze
        def ransack_id_predicate?(key)
          RANSACK_ID_PREDICATE_RE.match?(key.to_s)
        end

        # Sort parameter from the request
        def sort_param
          string_param(:sort)
        end

        # Pagination parameters
        # @return [Integer] the current page number
        def page
          string_param(:page)&.to_i || 1
        end

        # @return [Integer] the number of items per page
        def limit
          limit_param = string_param(:limit)&.to_i || 25
          [limit_param, 100].min # Max 100 per page
        end

        # Base scope, store-scoped (or parent-scoped for nested resources).
        # Deliberately free of CanCanCan: the Store API authorizes by ownership
        # — every account controller scopes through `current_user` — while the
        # Admin API layers `accessible_by` on top in its own subclass.
        def scope
          base_scope = if @parent.present?
                         @parent.send(parent_association)
                       else
                         store_scope
                       end
          base_scope = base_scope.includes(scope_includes) if scope_includes.any?
          base_scope = base_scope.preload_associations_lazily
          model_class.include?(Spree::TranslatableResource) ? base_scope.i18n : base_scope
        end

        # The store's rows of this model when the resource has no parent. A
        # model the store reaches through another record rather than an
        # association of its own — a commission line through its order —
        # names that path here, since `for_store` answers nothing for it.
        #
        # @return [ActiveRecord::Relation]
        def store_scope
          model_class.for_store(current_store)
        end

        # Action names treated as reads. Override in subclasses with custom
        # read-only member/collection actions (e.g. add `analytics`, `types`)
        # so they map to the `:show` ability instead of a write.
        def read_actions
          %w[index show]
        end

        # Maps the current request to the CanCanCan action used to scope the
        # collection. Read actions (see +read_actions+) map to `:show`; every
        # other request maps by HTTP method. Exposed so controllers that
        # override +scope+ can keep the same `accessible_by` action as the
        # base implementation.
        def ability_action_for_request
          return :show if read_actions.include?(action_name)

          case request.method
          when 'GET', 'HEAD' then :show
          when 'POST' then :create
          when 'PATCH', 'PUT' then :update
          when 'DELETE' then :destroy
          else
            raise ActionController::MethodNotAllowed, request.method
          end
        end

        # The ability action a nested resource needs on its PARENT: read
        # actions (see +read_actions+) need only `:show`; every write needs
        # `:update`, since mutating a nested collection is an update to the
        # parent (not a create/destroy of it). Distinct from
        # +ability_action_for_request+, which maps POST/DELETE to
        # `:create`/`:destroy` for the resource itself.
        def parent_ability_action
          read_actions.include?(action_name) ? :show : :update
        end

        # Parent authorization hook for nested controllers. A no-op in the
        # shared base for the same reason as +authorize_resource!+; the Admin
        # API overrides it so a role that can only view a parent cannot mutate
        # its nested collection.
        def authorize_parent!(parent); end

        # Override to specify the association name on @parent
        # Defaults to controller_name (e.g., 'wishlist_items' for WishlistItemsController)
        def parent_association
          controller_name
        end

        # Override in subclass to eager load associations that don't work well
        # with ar_lazy_preload (e.g., prices, stock_levels)
        def scope_includes
          []
        end

        # Override in subclass to define the model
        def model_class
          raise NotImplementedError, 'Subclass must implement model_class'
        end

        # Override in subclass to define the serializer class
        def serializer_class
          raise NotImplementedError, 'Subclass must implement serializer_class'
        end

        def permitted_params
          normalize_params(params.permit(*permitted_attributes))
        end

        # This resource's writable attributes, plus anything extensions have
        # declared on the model. Override +resource_permitted_attributes+ rather
        # than this, so the extension union is not lost.
        def permitted_attributes
          with_nested_additional_permitted_attributes(resource_permitted_attributes) + model_additional_permitted_attributes
        end

        # Nested lists this resource writes, keyed by param name, mapped to the
        # model each entry becomes — +{ media: Spree::Media }+ lets an
        # extension's +Spree::Media.additional_permitted_attributes+ ride the
        # product's +media+ entries, not only the media endpoint.
        #
        # @return [Hash{Symbol => Class}]
        def nested_permitted_models
          {}
        end

        # The resource's writable attributes: its `request_params`
        # declaration, or an override in the subclass.
        def resource_permitted_attributes
          return declared_permitted_attributes if request_params_schema

          raise NotImplementedError, 'Subclass must declare request_params, or implement resource_permitted_attributes or permitted_params'
        end

        # Attributes extensions have declared on the model via
        # +Spree::Product.additional_permitted_attributes += [...]+.
        #
        # Guarded on both sides: a controller need not define +model_class+
        # (and one that does may raise NotImplementedError), and
        # `Spree.base_class` is host-overridable, so the class_attribute is not
        # guaranteed to be inherited from Spree::Base.
        def model_additional_permitted_attributes
          return [] unless respond_to?(:model_class, true)

          additional_permitted_attributes_for(model_class)
        rescue NotImplementedError
          []
        end

        # What extensions declared writable on +model+. `Spree.base_class` is
        # host-overridable, so the class_attribute may not be there at all.
        #
        # @param model [Class]
        # @return [Array]
        def additional_permitted_attributes_for(model)
          Array(model.try(:additional_permitted_attributes))
        end

        def with_nested_additional_permitted_attributes(attributes)
          return attributes if nested_permitted_models.empty?

          attributes.map do |attribute|
            next attribute unless attribute.is_a?(Hash)

            attribute.to_h do |name, nested|
              model = nested_permitted_models[name.to_sym]
              additional = model ? additional_permitted_attributes_for(model) : []
              [name, additional.any? && nested.is_a?(Array) ? nested + additional : nested]
            end
          end
        end
      end
    end
  end
end
