module Spree
  module AgentTools
    # What the generic tools are allowed to look at.
    #
    # Not a hand-written list: the Admin API's controllers already declare
    # their model, serializer and permission scope, so the map is derived from
    # them — `spree_api` registers one entry per admin resource controller
    # after the classes load. Core owns the structure and the refusal below;
    # a resource no controller serves is not reachable by any agent.
    #
    # Permissions therefore mirror the controllers by construction rather than
    # by convention: the catalog has no `read_price_lists`, and the price-lists
    # controller rides `read_products`, so the derived entry does too.
    class ResourceMap
      # A registered resource whose model has no store scoping. Raised rather
      # than quietly leaking another store's records.
      UnscopedResourceError = Class.new(StandardError)

      # The parent segment of a nested path: `/promotions/:promotion_id/promotion_rules`
      # names `promotions`.
      PARENT_SEGMENT = %r{/(?<parent>[a-z_]+)/:[a-z_]+_id(?:/|\z)}

      Entry = Struct.new(:key, :model_name, :permission, :serializer_name,
                         :dashboard_path, :scope_name, :write_permission,
                         :writable_attributes, :create_workflow_key, :update_workflow_key,
                         :distinct, :api_paths, :index_paths, :access_permissions, :parent_permissions,
                         keyword_init: true) do
        # Whether this caller may read the resource, under `parent` when given.
        #
        # Imports and exports have no key of their own: each record is gated
        # by the scope of the resource it carries. They list those keys in
        # `access_permissions`, and holding any one of them is enough to
        # reach the endpoint, which filters to the records that key covers.
        #
        # A resource listed under several parents by different controllers
        # (an order's timeline and a customer's are both `activities`) is
        # guarded by whichever controller a call reaches, so a read under a
        # parent asks for that controller's key. Asked without one, a
        # resource reached only under a parent is readable when any of its
        # parents' keys is held; one whose `action` runs at the top level asks
        # for the key of the controller serving it there.
        #
        # @param context [Spree::AgentTools::Context]
        # @param parent [String, nil] the parent resource key the call runs under
        # @param action [Symbol] the operation the call reaches
        # @return [Boolean]
        def readable_by?(context, parent: nil, action: :index)
          return access_permissions.any? { |key| context.holds?(key) } if access_permissions
          return context.permitted?(parent_permissions.fetch(parent.to_s, permission)) if parent.present? && parent_permissions.present?
          return context.permitted?(permission) if parent.present? || parent_permissions.blank? || top_level?(action)

          parent_permissions.values.uniq.any? { |key| context.permitted?(key) }
        end

        # Every key that can open this resource.
        #
        # @return [Array<String>]
        def permission_keys
          access_permissions || [permission, *Hash(parent_permissions).values].uniq
        end

        # The Admin API path for one of this resource's operations, which is
        # how a tool reaches it.
        #
        # @param action [Symbol] :index, :show, :create, :update, :destroy
        # @return [String, nil]
        def api_path(action)
          Array(api_paths).to_h[action.to_sym]
        end

        # Whether a tool can dispatch to this resource's collection on its own.
        #
        # A resource reached only under a parent is not: the tool has no
        # parent id to put in the path, and dispatching the template as it
        # stands answered "Promotion not found" for a search of promotion
        # rules, which a model repeats as a fact about the store.
        #
        # @return [Boolean]
        def dispatchable?
          top_level?(:index)
        end

        # Whether `action` has a path that runs outside any parent.
        #
        # @param action [Symbol]
        # @return [Boolean]
        def top_level?(action)
          api_path(action).present? && !nested?(action)
        end

        # Whether the path a tool would dispatch `action` to runs under a
        # parent. Asked per action, because a resource can be listed at the
        # top level and written under its parent (`/variants`,
        # `/products/:product_id/variants`).
        #
        # @param action [Symbol]
        # @return [Boolean]
        def nested?(action = :index)
          parent_key(action).present?
        end

        # The resource key of the parent `action`'s path runs under, read
        # from the route rather than guessed from the model, so a renamed
        # nested route (`/orders/:order_id/items`) still names `orders`. The
        # innermost parent, for a path nested twice.
        #
        # @param action [Symbol]
        # @return [String, nil]
        def parent_key(action = :index)
          api_path(action).to_s.scan(PARENT_SEGMENT).flatten.last
        end

        # Whether a search may add DISTINCT.
        #
        # Postgres rejects SELECT DISTINCT beside an ORDER BY the select list
        # does not carry, which is why some controllers turn it off. Carried
        # from the controller rather than decided here, so a resource that
        # changes its mind is followed without a second list to maintain.
        #
        # @return [Boolean]
        def distinct?
          distinct.nil? ? true : distinct
        end

        # Whether the generic write tools may touch this resource.
        #
        # A declared workflow no longer excludes it: the generic writes
        # dispatch to the controller, which runs its own workflow, so there
        # is still exactly one way to write each thing and this is it.
        # What is left to answer is whether the endpoint accepts a body at
        # all.
        #
        # @return [Boolean]
        def generic_writes?
          write_permission.present?
        end

        # The attributes the Admin API would accept on a write, so the generic
        # tools offer exactly the same surface as the endpoint.
        #
        # @return [Array<String>]
        #
        # An update is checked against the update body where the document has
        # one: the create body names fields an update ignores (a store
        # credit's currency, a return's items), and accepting them reported a
        # change that never happened.
        #
        # @param action [Symbol, nil] :update for what an update accepts
        def writable_attribute_names(action = nil)
          names = action == :update ? update_attribute_names : []
          (names.presence || Array(writable_attributes)).map(&:to_s).sort
        end

        def update_attribute_names
          return [] if writable_attributes.blank? || !defined?(Spree::Api::AgentWriteSchemas)

          Spree::Api::AgentWriteSchemas.at(update: api_path(:update)).keys
        end

        # The record a nested resource is reached through — `order_id` for an
        # order's items, discounts and fees — or nil for a top-level one.
        #
        # @param action [Symbol]
        # @return [String, nil]
        def parent_param(action)
          param_in(api_path(action))
        end

        # The records this resource can be listed under, each with the
        # collection path that lists it there — claims under an order,
        # products under a category or collection, variants under a product.
        # A path nested twice is left out: one parent id cannot fill it.
        #
        # @return [Hash{String => String}] parent resource key => path
        def index_parents
          Array(index_paths.presence || api_path(:index)).each_with_object({}) do |path, parents|
            parent = ResourceMap.sole_parent(path)
            parents[parent] ||= path if parent
          end
        end

        # The parent resource key a search given `parent_id` runs under, or
        # nil when it is not listed under that kind of record.
        #
        # @param parent_id [String]
        # @return [String, nil]
        def parent_key_for(parent_id)
          index_parents.key(index_path_under(parent_id))
        end

        # The operation's path with its segments filled, or nil when a nested
        # resource was not given the record it lives under.
        #
        # A search given a parent runs on the collection under that parent,
        # chosen by the parent id's prefix, and is nil when the resource is
        # not listed under that kind of record. Listing the whole store
        # instead answered "the claims on order B" with every claim.
        #
        # Each value is percent-encoded so it stays one segment: a `?` or `/`
        # in an id would otherwise send the call to a different route than
        # the one the tool checked and the approver was shown. A path with a
        # segment left unfilled — a resource nested two levels deep — is nil
        # too, rather than dispatched with a placeholder in it.
        #
        # @param action [Symbol]
        # @param id [String, nil]
        # @param parent_id [String, nil]
        # @return [String, nil]
        def path_for(action, id: nil, parent_id: nil)
          path = action.to_sym == :index && parent_id.present? ? index_path_under(parent_id) : api_path(action)
          return if path.blank?

          path = path.sub(':id', ERB::Util.url_encode(id.to_s)) if id.present?
          parent = param_in(path)
          if parent
            return if parent_id.blank?

            path = path.sub(":#{parent}", ERB::Util.url_encode(parent_id.to_s))
          end
          path unless path.match?(/:[a-z_]+/)
        end

        # The associations the show operation will include when asked, read
        # from the serializer that renders it.
        #
        # A record's associations are left out by default because a full
        # admin payload is more than a model's context should hold. Without
        # knowing the names, a model cannot ask for the one it needs — it
        # fetched a product and saw no variants at all.
        #
        # @return [Array<String>]
        def expandable_associations
          @expandable_associations ||= ResourceMap.expandable_associations_of(serializer_class)
        rescue StandardError
          []
        end

        # The STI family this resource is, when its rows are selected by a
        # `type` the model's own registry resolves — payment methods, seller
        # requirements, promotion rules. Nil for an ordinary resource.
        #
        # @return [Class, nil]
        def typed_family
          typed_family_class(model_class)
        end

        # The STI family behind each list-valued attribute whose rows carry a
        # `type` — a promotion's `rules` and `actions`, a price list's
        # `rules`. The attribute is the short name the write accepts; the
        # association behind it carries the model's prefix
        # (`promotion_rules`), which is how the two are matched.
        #
        # @return [Hash{String => Class}] attribute => family class
        def nested_typed_families
          nested_collection_shapes.each_with_object({}) do |(name, fields), families|
            next unless fields.any? { |field| field['name'] == 'type' }

            family = typed_family_class(typed_association_for(name)&.klass)
            families[name] = family if family
          end
        rescue StandardError
          {}
        end

        def typed_association_for(name)
          reflections = model_class.reflect_on_all_associations(:has_many)
          reflections.find { |reflection| reflection.name.to_s == name } ||
            reflections.find { |reflection| reflection.name.to_s.end_with?("_#{name}") }
        end

        def typed_family_class(klass)
          return unless klass.respond_to?(:subclass_registry) && klass.subclass_registry

          klass
        rescue StandardError
          nil
        end

        # The shape of each attribute that carries a list of records — a
        # product's `variants`, an order's `items`.
        #
        # A model that is only told the key exists sends the records one at a
        # time to their own endpoints instead, which costs several round trips
        # and, where the parent reconciles its list, leaves behind whatever
        # the first write created.
        #
        # @return [Hash{String => Array<String>}] attribute => the keys of one row
        def nested_collection_shapes
          return {} unless defined?(Spree::Api::AgentWriteSchemas)

          schemas = Spree::Api::AgentWriteSchemas.for(key).presence || Spree::Api::AgentWriteSchemas.at(api_paths)
          schemas.each_with_object({}) do |(name, schema), shapes|
            next unless schema.is_a?(Hash) && schema['type'] == 'array'

            # A row's shape is published as a component too, so the array
            # points at one rather than describing its items inline.
            row = Spree::Api::AgentWriteSchemas.resolve_schema(schema['items'])
            properties = row&.dig('properties')
            next unless properties.is_a?(Hash) && properties.any?

            # Names alone left an agent to guess: it sent a number where the
            # endpoint wanted a decimal string, and omitted a field the model
            # requires, learning both from a 422. The type and the
            # requirement are already in the published schema.
            required = Array(row['required'])
            shapes[name.to_s] = properties.keys.sort.map do |field|
              { 'name' => field,
                'type' => properties.dig(field, 'type'),
                'required' => required.include?(field) }
            end
          end
        rescue StandardError
          {}
        end
        # Where this record lives in the dashboard, so an answer links to it
        # rather than describing where to look. Store-relative — the panel
        # prefixes the current store segment.
        #
        # @param record [ActiveRecord::Base]
        # @return [String, nil]
        def dashboard_path_for(record)
          return if dashboard_path.blank?

          format(dashboard_path, id: record.prefixed_id)
        end

        # @return [Class]
        def model_class
          model_name.constantize
        end

        # The prefix of this resource's ids (`or` for orders), or nil.
        #
        # @return [String, nil]
        def id_prefix
          model_class.try(:_prefix_id_prefix).presence
        rescue NameError
          nil
        end

        # Records of this kind the asking admin may see.
        #
        # Takes the context rather than the store so the ability filter cannot
        # be skipped by forgetting to apply it: store scoping answers tenancy,
        # `accessible` answers which records within that tenant — the same two
        # steps an Admin API controller takes.
        #
        # @param context [Spree::AgentTools::Context]
        # @param action [Symbol]
        # @return [ActiveRecord::Relation]
        def scope_for(context, action = :show)
          relation = model_class.for_store(context.store)

          # `Spree::Base.for_store` falls back to the bare class when a model
          # has no matching Store association, returning EVERY store's rows.
          # A model that defines its own `for_store` (a single-store
          # resource's scope) has made a deliberate choice; inheriting the
          # fallback is an accident. Only the accident is
          # refused, because serving another store's records to an assistant
          # that reads them aloud is worse than a missing resource.
          if model_class.method(:for_store).owner == Spree::Base.singleton_class && relation.equal?(model_class)
            raise UnscopedResourceError, key
          end

          # A resource that is a slice of a model rather than the whole of it
          # (draft orders among orders) narrows further.
          relation = relation.public_send(scope_name) if scope_name.present?

          context.accessible(relation, action)
        end

        # Whether this resource's scoping is deliberate — either a real
        # store relation, or a model that owns its `for_store`.
        #
        # @return [Boolean]
        def store_scoped?
          model_class.method(:for_store).owner != Spree::Base.singleton_class ||
            !model_class.for_store(Spree::Store.new).equal?(model_class)
        rescue StandardError
          false
        end

        # @return [Class] the admin serializer for this resource
        def serializer_class
          serializer_name.constantize
        end

        # Fields the model actually allows filtering and sorting on. Reused from
        # the model's own Ransack allowlist so the assistant can never query a
        # field the API would refuse.
        #
        # @return [Array<String>]
        def filterable_fields
          model_class.ransackable_attributes.sort
        end

        # Named queries the model exposes — `in_stock`, `out_of_stock`,
        # `price_lte` and so on. These answer the questions merchants actually
        # ask ("what's out of stock?") and cannot be expressed as an attribute
        # filter, because the answer lives across stock levels rather than in a
        # column. Passed as bare keys rather than `field_predicate` pairs.
        #
        # @return [Array<String>]
        def filterable_scopes
          model_class.ransackable_scopes.map(&:to_s).sort
        end

        private

        def param_in(path)
          Array(path&.scan(/:([a-z_]+)/)).flatten.reject { |name| name == 'id' }.first
        end

        # One parent needs no matching; the endpoint answers for an id of the
        # wrong kind. Several are told apart by the id's prefix (`ctg_` is a
        # category, `coll_` a collection).
        def index_path_under(parent_id)
          parents = index_parents
          return parents.values.first if parents.one?

          prefix = parent_id.to_s[/\A([a-z]+)_/, 1]
          parents.find { |key, _path| prefix && ResourceMap.find(key)&.id_prefix == prefix }&.last
        end
      end


      class << self
        # How the map fills itself the first time it is read. `spree_api` sets
        # this to its controller walk; core owns only the structure, so an
        # installation without the API engine simply has an empty map.
        #
        # @return [#call, nil]
        attr_accessor :deriver

        # @return [Array<Entry>] every registered resource, in registration order
        def all
          derive!
          entries.values
        end

        # Registers one resource. Called by `spree_api` for each admin resource
        # controller; an extension with its own admin controller is picked up
        # by the same walk, so nothing registers by hand.
        #
        # Re-registering a key replaces it, because the walk runs again on every
        # code reload in development.
        #
        # @param key [String, Symbol] the resource key agents address it by
        # @param model_name [String]
        # @param permission [String] the `read_*` key gating it
        # @param serializer_name [String]
        # @param dashboard_path [String, nil] a `%<id>s` format string
        # @param scope_name [Symbol, nil] narrows the model to a slice of itself
        # @param write_permission [String, nil] the `write_*` key, absent when
        #   the controller offers no writes
        # @param writable_attributes [Array<Symbol>] what a write may set
        # @param create_workflow_key [String, nil] set when the controller
        #   declares a create workflow, which the generic write defers to
        # @param update_workflow_key [String, nil] likewise for updates
        # @param distinct [Boolean, nil] false where the controller disables
        #   DISTINCT on its own collection, which Postgres requires when the
        #   sort column is not in the select list
        # @param index_paths [Array<String>, nil] every collection path the
        #   resource is listed at, the nested ones under a parent included
        # @param access_permissions [Array<String>, nil] keys any one of which
        #   opens the resource, in place of `permission`
        # @param parent_permissions [Hash{String => String}, nil] the `read_*`
        #   key the controller serving each parent's route enforces, where
        #   controllers with different keys share the resource
        # @return [Entry]
        def register(key:, model_name:, permission:, serializer_name:, dashboard_path: nil, scope_name: nil,
                     write_permission: nil, writable_attributes: [], create_workflow_key: nil,
                     update_workflow_key: nil, distinct: nil, api_paths: nil, index_paths: nil,
                     access_permissions: nil, parent_permissions: nil)
          entry = Entry.new(key: key.to_s, model_name: model_name, permission: permission,
                            serializer_name: serializer_name, dashboard_path: dashboard_path,
                            scope_name: scope_name, write_permission: write_permission,
                            writable_attributes: writable_attributes,
                            create_workflow_key: create_workflow_key,
                            update_workflow_key: update_workflow_key,
                            distinct: distinct,
                            api_paths: api_paths&.to_a,
                            index_paths: index_paths,
                            access_permissions: access_permissions,
                            parent_permissions: parent_permissions.presence)
          entries[entry.key] = entry
        end

        # The one parent resource key a path runs under, or nil for a
        # top-level path or one nested twice, which one parent id cannot fill.
        #
        # @param path [String]
        # @return [String, nil]
        def sole_parent(path)
          return unless path.to_s.scan(/:[a-z_]+_id\b/).one?

          path.scan(PARENT_SEGMENT).flatten.first
        end

        # Forgets every registration, so the derivation can run again from
        # scratch on a code reload.
        #
        # @return [void]
        def reset!
          @entries = {}
        end

        # @param key [String]
        # @return [Entry, nil]
        def find(key)
          derive!
          entries[key.to_s]
        end

        # Marks the map for rebuilding on its next read. Called on every code
        # reload, because a controller edited in development changes what the
        # map should say — but the rebuild itself waits for a reader.
        #
        # @return [void]
        def stale!
          @derived = false
        end

        # Fills the map once, from whatever `deriver` was registered.
        #
        # Under a mutex, because the deriver rebuilds in place — it clears the
        # map and registers each entry — so a second thread reading between
        # those two moments would see an empty map and report every resource
        # as unknown.
        #
        # The flag is cleared again if the deriver raises: the map is empty by
        # then, and leaving it marked derived would answer "unknown resource"
        # for the rest of the process, since `stale!` only runs at boot and on
        # reload. A failed derivation is retried by the next caller instead.
        #
        # @return [void]
        def derive!
          return if @derived || deriver.nil?

          derive_mutex.synchronize do
            return if @derived

            # Set before calling, so a deriver that reads the map while filling
            # it does not recurse.
            @derived = true
            begin
              deriver.call
            rescue StandardError
              @derived = false
              raise
            end
          end
        end

        # Resources this caller may read, so a tool description lists only what
        # they can actually ask about.
        #
        # @param context [Spree::AgentTools::Context]
        # @return [Array<Entry>]
        def available_for(context)
          all.select { |entry| entry.readable_by?(context) }
        end

        # The associations a serializer includes when asked, read from its
        # source and the serializers it inherits from: a serializer inherits
        # most of its conditional associations from the Store API one it
        # extends.
        #
        # @param serializer [Class, nil]
        # @return [Array<String>]
        def expandable_associations_of(serializer)
          classes = Array(serializer&.ancestors).select do |ancestor|
            ancestor.is_a?(Class) && ancestor.name.to_s.include?('Serializer')
          end

          classes.flat_map { |klass| expand_names_in(klass) }.uniq.sort
        rescue StandardError
          []
        end

        # The keys of every association a serializer declares, expanded on
        # request or always included. Below the top level an expand can pass
        # through either: the API forwards nested expands into an association
        # it writes unconditionally as well.
        #
        # @param serializer [Class, nil]
        # @return [Array<String>]
        def association_names_of(serializer)
          Array(serializer&._attributes).filter_map do |key, attribute|
            attribute = attribute.instance_variable_get(:@body) if attribute.is_a?(Alba::ConditionalAttribute)
            key.to_s if attribute.is_a?(Alba::Association)
          end
        rescue StandardError
          []
        end

        # The serializer an expanded association is written with, so a dotted
        # expand such as `items.variant` can be checked one level down. Read
        # off the association's declaration. Nil when that cannot be told
        # without a record, such as a serializer chosen per object.
        #
        # @param serializer [Class, nil]
        # @param name [String] the association's key in the response
        # @return [Class, nil]
        def nested_serializer(serializer, name)
          attribute = serializer&._attributes&.[](name.to_sym)
          attribute = attribute.instance_variable_get(:@body) if attribute.is_a?(Alba::ConditionalAttribute)
          return unless attribute.is_a?(Alba::Association)

          resource = attribute.instance_variable_get(:@resource)
          resource = resource.call if resource.is_a?(Proc) && resource.arity.zero?
          resource = resource.to_s.safe_constantize if resource.is_a?(String) || resource.is_a?(Symbol)
          resource if resource.is_a?(Class)
        rescue StandardError
          nil
        end

        private

        def entries
          @entries ||= {}
        end

        def expand_names_in(klass)
          file = serializer_file(klass)
          return [] if file.nil?

          # Comment lines are skipped: the base serializer explains `expand?`
          # with an example, which put `variants` on every resource's list.
          code = File.readlines(file).reject { |line| line.lstrip.start_with?('#') }.join
          code.scan(/expand\?\('([a-z_]+)'\)/).flatten
        rescue StandardError
          []
        end

        # The file the autoloader maps the class to, under whichever engine
        # holds it. `const_source_location` is the fallback: it names the file
        # that first touched the constant, which for a serializer another one
        # inherits from was the subclass's file.
        def serializer_file(klass)
          relative = "#{klass.name.underscore}.rb"
          found = Rails.autoloaders.main.dirs.lazy.map { |dir| File.join(dir, relative) }.find { |path| File.exist?(path) }
          found || Object.const_source_location(klass.name)&.first.then { |path| path if path && File.exist?(path) }
        end

        def derive_mutex
          @derive_mutex ||= Mutex.new
        end
      end
    end
  end
end
