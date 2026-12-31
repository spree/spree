module Spree
  module Api
    module V3
      module Seller
        # A seller's own products.
        #
        # The first consumer of `Seller::ResourceController`, and the shape
        # every seller-side collection follows: the anchor roots `scope` in
        # `current_seller.products`, so listing, finding, updating and
        # deleting can only ever touch this seller's rows — a product id that
        # belongs to another seller is a 404, not a 403, since the caller
        # cannot tell whether it exists.
        #
        # Owned products only. Variants a seller lists against a shared
        # master-catalog product are a separate surface (the shared catalog
        # phase) and do not belong to this seller through `products`.
        #
        # What a seller may change is narrower than the operator's set. Tax
        # category and `promotionable` are marketplace configuration, and so
        # is how a product is filed: categories, collections and tags are the
        # marketplace's own merchandising, set when the operator reviews the
        # listing. The product type and the delivery profile are the seller's
        # to pick — from the marketplace's list — because the type is what
        # hands their product its option types, and the profile is what
        # decides how their goods can be shipped at all
        # (docs/plans/6.0-multi-vendor-marketplace.md, Decision 13). So are
        # the markets a product is kept out of: a distribution agreement is
        # the seller's to honour (docs/plans/6.1-product-market-availability.md).
        #
        # Tags are the clearest case — they are tenanted to the store
        # (`acts_as_taggable_tenant :store_id`), so a seller typing one would
        # be writing into the marketplace's shared vocabulary rather than
        # labelling their product
        # (docs/plans/6.0-multi-vendor-marketplace.md).
        class ProductsController < Seller::ResourceController
          # The statuses a seller may move a selection to, each paired with the
          # workflow that gets it there. A map rather than a status list
          # because these moves are not attribute writes: taking a listing down
          # settles the submission the seller had open, which `update_all`
          # would leave sitting as `pending` forever.
          SELLER_BULK_STATUS_WORKFLOWS = {
            'draft' => -> { Spree.product_draft_workflow },
            'archived' => -> { Spree.product_archive_workflow }
          }.freeze

          PRICE_SORTS = { 'price' => :ascend_by_price, '-price' => :descend_by_price }.freeze

          scoped_resource :products

          request_params :product do |body|
            body.attribute :name, :string, required: true, on: :create, example: 'Hand-thrown mug'
            body.attribute :description, :string
            body.attribute :slug, :string, example: 'hand-thrown-mug'
            body.attribute :meta_title, :string
            body.attribute :meta_description, :string
            body.attribute :meta_keywords, :string
            body.attribute :metadata, :hash
            body.attribute :product_type_id, :id,
              nullable: true,
              description: "The marketplace's product type this product is listed against, from the product types endpoint. Null detaches it. Saving with a type seeds its option types onto the product."
            body.attribute :delivery_profile_id, :id,
              description: "Which of the marketplace's delivery profiles the product ships under. A new product sent without one lands on the profile marked default."
            body.attribute :market_availability, :string,
                           choices: Spree::Product::MARKET_AVAILABILITY_MODES,
                           description: 'Which markets may see and buy the product: `all` (the default), ' \
                                        '`all_except` the markets in `market_ids`, or `only` those markets. ' \
                                        'A product a market excludes is hidden there everywhere, including its own URL.'
            body.attribute :market_ids, :array,
                           of: :id,
                           description: 'The markets `market_availability` names (`mkt_...`). Required unless the mode is `all`.'
            body.attribute :prices, :array, of: Spree::Api::V3::Seller::PriceRequestSchema,
              description: "Shorthand for a simple (no-options) product: per-currency prices that forward to the product's sole variant."
            # `external_url` stays out for the same reason it does on the
            # operator's endpoint: it would make the server fetch a URL the
            # caller chose.
            body.attribute :media, :array,
                           as: 'SellerProductMediaParams',
                           description: 'Files to add or update: `signed_id` attaches a fresh upload; ' \
                                        '`id` updates one already there. A file left out stays; remove ' \
                                        'one with `DELETE /products/{product_id}/media/{id}`.' do |media_item|
              media_item.attribute :id, :id
              media_item.attribute :signed_id, :string, description: 'A `signed_id` from `POST /files`.'
              media_item.include_attributes Spree::Api::V3::MediaRequestSchema
              media_item.attribute :variant_ids, :array, of: :id,
                description: 'Replaces the variants this media is linked to. An empty list clears them.'
            end
            body.attribute :variants, :array,
              as: 'ProductVariantParams',
              description: 'The variants, as a whole: one absent from the list is removed. Pass `id` to update an existing variant.' do |variant|
              variant.extends Spree::Api::V3::Seller::VariantRequestSchema
              variant.attribute :id, :id
            end
          end

          request_params 'ProductBulkSubmitParams', action: :bulk_submit do |body|
            body.attribute :ids, :array, of: :id,
              required: true,
              description: 'Only drafts and rejected listings are submitted; the rest are counted in `skipped_count`.'
          end

          request_params 'ProductBulkDestroyParams', action: :bulk_destroy do |body|
            body.attribute :ids, :array, of: :id,
              required: true,
              description: "Ids outside this seller's catalog are ignored; products the store refuses to delete are counted in `skipped_count`."
          end

          request_params 'ProductBulkStatusParams', action: :bulk_status_update do |body|
            body.attribute :ids, :array, of: :id, required: true, example: ['prod_UkLWZg9DAJ']
            body.attribute :status, :string,
              required: true,
              choices: SELLER_BULK_STATUS_WORKFLOWS.keys,
              description: 'A listing goes on sale only when the marketplace approves it, so there is no bulk route onto `active`.'
          end

          before_action :set_status_resource, only: [:submit, :draft, :archive]
          before_action :refuse_unknown_options_for_legacy_workflow, only: [:create, :update]
          before_action :require_ids!, only: [:bulk_submit, :bulk_status_update, :bulk_destroy]

          # DELETE /api/v3/seller/products/:id
          def destroy
            result = Spree.product_destroy_workflow.call(product: @resource)

            if result.success?
              head :no_content
            else
              render_result_error(result)
            end
          end

          # PATCH /api/v3/seller/products/:id/submit
          #
          # Asking the marketplace to put this product on sale.
          def submit
            run_status_workflow(Spree.product_propose_workflow,
                                submitted_by: try_spree_current_user)
          end

          # PATCH /api/v3/seller/products/:id/draft
          #
          # Taking a listing back down. Withdrawing your own product is not a
          # review decision, so it needs nobody's approval.
          def draft
            run_status_workflow(Spree.product_draft_workflow)
          end

          # PATCH /api/v3/seller/products/:id/archive
          def archive
            run_status_workflow(Spree.product_archive_workflow)
          end

          # POST /api/v3/seller/products/bulk_submit
          # Body: { ids: [...] }
          #
          # Asking the marketplace to review a selection.
          def bulk_submit
            authorize! :update, model_class

            # Judged on whether the product moved, not on the result: where a
            # store auto-approves, Propose commits the submission and then
            # chains into Approve, returning *its* result. A product that went
            # into review and then failed to go on sale was still submitted,
            # and counting it as skipped would tell the seller their draft was
            # not eligible when it is now sitting in review.
            render json: run_bulk(seller_bulk_scope(:update)) { |product|
              was = product.status

              Spree.product_propose_workflow.call(product: product,
                                                  submitted_by: try_spree_current_user)

              # A product Propose refused is untouched; one it accepted is in
              # review or already through it. The saved value, not the
              # attribute: a refused update leaves the new status unsaved on
              # the record, and a rolled-back one restores what was stored.
              product.status_in_database != was
            }
          end

          # POST /api/v3/seller/products/bulk_status_update
          # Body: { ids: [...], status: 'draft' | 'archived' }
          #
          # The two moves a seller makes alone. `active` is absent by design:
          # a listing goes on sale when the operator approves it, so there is
          # no status a seller can assign that reaches it
          # (docs/plans/6.0-seller-product-submission.md).
          def bulk_status_update
            authorize! :update, model_class

            resolve_workflow = SELLER_BULK_STATUS_WORKFLOWS[params[:status].to_s]

            if resolve_workflow.nil?
              return render_error(
                code: 'invalid_status',
                message: I18n.t('spree.errors.messages.invalid_status'),
                status: :unprocessable_content
              )
            end

            # Resolved at call time, not at load: the workflow is a
            # configurable dependency, so a host that swaps it must be honoured
            # rather than frozen into the constant at boot.
            run_bulk_workflow(resolve_workflow.call)
          end

          # DELETE /api/v3/seller/products/bulk_destroy
          # Body: { ids: [...] }
          def bulk_destroy
            authorize! :destroy, model_class

            # Scoped by `:destroy` rather than reusing `bulk_collection`,
            # which is `:update`-scoped: a seller who may edit their catalog
            # but not delete from it must not delete through the bulk route.
            #
            # `Products::Destroy` exists so a store can refuse a deletion, so
            # this reports refusals like the status actions do — a product that
            # survives while the response says it was deleted is the one
            # outcome a merchant must never be shown.
            render json: run_bulk(seller_bulk_scope(:destroy)) { |product|
              Spree.product_destroy_workflow.call(product: product)
            }
          end

          protected

          def model_class
            Spree::Product
          end

          def serializer_class
            Spree.api.seller_product_serializer
          end

          # The same workflows the operator's endpoint runs, so a seller's write
          # gets the nested variant and media handling and the validate hooks
          # rather than a bare assign_attributes.
          def create_workflow
            Spree.product_create_workflow
          end

          def update_workflow
            Spree.product_update_workflow
          end

          def nested_permitted_models
            { media: Spree::Media, variants: Spree::Variant }
          end

          # The workflow builds its own product, which would leave a seller's
          # listing unowned. Handing it one built through `current_seller.products`
          # keeps the seller on the record, whatever the payload claims.
          # `seller:` applies the store's rule for options a seller adds.
          def create_workflow_arguments
            super.merge(record: build_resource, **seller_argument(create_workflow))
          end

          def update_workflow_arguments
            super.merge(seller_argument(update_workflow))
          end

          def permitted_params
            attrs = params.permit(*permitted_attributes)

            # Assigned only when present: writing a nil `prices` or
            # `stock_levels` key reaches the association setter as nil, which
            # raises rather than meaning "leave alone".
            attrs[:prices] = default_price_currencies(attrs[:prices]) if attrs.key?(:prices)
            attrs[:product_type_id] = own_product_type_id(attrs[:product_type_id]) if attrs.key?(:product_type_id)
            attrs[:delivery_profile_id] = own_delivery_profile_id(attrs[:delivery_profile_id]) if attrs.key?(:delivery_profile_id)

            attrs[:variants] = attrs[:variants]&.map do |variant|
              variant = variant.merge(prices: default_price_currencies(variant[:prices])) if variant.key?(:prices)
              variant = variant.merge(stock_levels: own_stock_levels(variant[:stock_levels])) if variant.key?(:stock_levels)
              variant
            end

            attrs
          end

          # A price the client did not name a currency for is priced in the
          # store's. `Variant#prices=` matches base prices on the currency it is
          # handed and drops the ones missing from the payload, so a guessed
          # currency does not merely add a stray price — it removes the right
          # one. Blank counts as unnamed: an empty form field would otherwise
          # key a price on "".
          def default_price_currencies(prices)
            return prices if prices.blank?

            prices.map do |price|
              price[:currency].present? ? price : price.merge(currency: Spree::Current.currency)
            end
          end

          # A type or a profile is picked from the marketplace's own list, so
          # the id is resolved against this seller's store here rather than
          # handed to the model: a type from another store would seed its
          # option types onto the product, and a picker value that cannot
          # exist for this seller is a 404, not a validation error. Blank
          # detaches the type; a product always carries a profile, so blank
          # there is left for the model to refuse.
          def own_product_type_id(value)
            return nil if value.blank?

            current_store.product_types.find_by_prefix_id!(value).id
          end

          def own_delivery_profile_id(value)
            return nil if value.blank?

            current_store.delivery_profiles.find_by_prefix_id!(value).id
          end

          # Stock belongs to the warehouse it sits in, and a seller has their
          # own. `Variant#stock_levels=` resolves a location against the
          # product's *store*, which on a marketplace spans every seller — so a
          # payload naming somebody else's warehouse would write into it. The
          # ids are narrowed to this seller's here, where `current_seller` is
          # known; an id from elsewhere is dropped, matching how the model
          # already skips one it cannot resolve.
          def own_stock_levels(stock_levels)
            return stock_levels if stock_levels.blank?

            own_ids = current_seller.stock_locations.pluck(:id).to_set

            stock_levels.select do |level|
              id = Spree::StockLocation.decode_own_prefixed_id(level[:stock_location_id])
              id.present? && own_ids.include?(id)
            end
          end

          def collection_includes
            [:default_variant, :primary_media, :market_availability_entries]
          end

          # Sorted by the scopes the operator's list uses: PostgreSQL refuses a
          # distinct list ordered by the price subquery Ransack would write.
          def apply_collection_sort(collection)
            price_sort = PRICE_SORTS[sort_param]
            price_sort ? collection.reorder(nil).public_send(price_sort) : super
          end

          private

          def seller_argument(workflow)
            takes_seller?(workflow) ? { seller: current_seller } : {}
          end

          def takes_seller?(workflow)
            parameters = workflow.instance_method(:perform).parameters
            return true if parameters.any? { |type, name| %i[key keyreq].include?(type) && name == :seller }

            # `**options` accepts `seller:` whatever the workflow does with it,
            # so it counts only on a workflow built on Spree's own.
            parameters.any? { |type, _name| type == :keyrest } && workflow.include?(Spree::Products::SellerOptions)
          end

          # A product workflow a store replaced before 6.2 does not take
          # `seller:`, and would create a seller's options as staff do. Such
          # a save refuses every option the marketplace lacks, as before.
          def refuse_unknown_options_for_legacy_workflow
            workflow = action_name == 'create' ? create_workflow : update_workflow
            return if takes_seller?(workflow)

            Spree::Deprecation.warn(
              "#{workflow.name}#perform does not take `seller:`, so sellers cannot add options through it. " \
              'Accept `seller:` and pass it on. Required in Spree 6.5.'
            )
            authorize_resource!(build_resource, :create) if action_name == 'create'

            additions = Spree::OptionAdditions.new(store: current_store, seller: current_seller, level: 'none')
            variants = params.permit(variants: [{ options: %i[name value] }])[:variants]
            refusals = additions.refusals(Spree::OptionAdditions.option_pairs(variants))
            return if refusals.empty?

            errors = ActiveModel::Errors.new(Spree::Product.new)
            Spree::OptionAdditions.add_refusal_errors(errors, refusals)
            render_validation_error(errors)
          end

          # 422s when the caller omits `ids` entirely, matching the operator's
          # bulk endpoints. An explicit empty array is a no-op, which is what a
          # UI whose selection was cleared between render and submit sends.
          def require_ids!
            return if params.key?(:ids)

            render_error(
              code: 'missing_ids',
              message: 'ids is required (send an empty array to no-op).',
              status: :unprocessable_content
            )
          end

          # The selection, rooted in this seller's own catalog.
          #
          # Deliberately not the shared `BulkOperations#bulk_collection`, which
          # roots at `for_store(current_store)` — on a marketplace that is
          # every seller's catalog, so one seller's ids param would reach
          # another's products. Ids outside this seller's rows are dropped
          # silently, exactly as the operator's endpoints drop ids from
          # another store.
          #
          # @param action [Symbol] the ability action to scope by
          # @return [ActiveRecord::Relation]
          def seller_bulk_scope(action)
            current_seller.products.accessible_by(current_ability, action).
              where(id: decode_bulk_ids(params[:ids]))
          end

          # Runs a status workflow over the selection, one record at a time.
          #
          # A loop rather than `update_all`: each of these moves has side
          # effects the column write does not carry — settling an open
          # submission, announcing the change — and every workflow refuses a
          # product it cannot legally move. A refusal is skipped rather than
          # fatal, so a mixed selection still moves the rows that can move and
          # the response says how many did not
          # (docs/plans/6.0-seller-product-submission.md).
          def run_bulk_workflow(workflow, **arguments)
            render json: run_bulk(seller_bulk_scope(:update)) { |product|
              workflow.call(product: product, **arguments)
            }
          end

          # Runs a per-record operation over a selection and counts what
          # happened.
          #
          # Each record is rescued on its own. Every one of these workflows
          # opens its own transaction, so a raise partway through leaves the
          # records before it committed — letting it escape would answer a
          # half-done batch with "none of them worked", which is the one
          # description of the outcome that is certainly false. A record that
          # raises is counted as skipped, exactly like one that refused.
          #
          # @return [Hash] the response payload
          def run_bulk(records)
            done = 0
            skipped = 0

            records.each do |record|
              begin
                bulk_succeeded?(yield(record)) ? done += 1 : skipped += 1
              rescue StandardError => error
                # Surfaced rather than swallowed: a raise here is a bug or a
                # host hook misbehaving, and the count alone would never lead
                # anyone to it.
                Rails.error.report(error, handled: true, context: { product_id: record.id })
                skipped += 1
              end
            end

            payload = { product_count: done }
            # Only when it happened: a key on every response would tell clients
            # that never skip anything that nothing was skipped.
            payload[:skipped_count] = skipped if skipped.positive?
            Spree.api.seller_bulk_product_result_serializer.new(payload).to_h
          end

          # A block may answer with the workflow's own Result, or with a plain
          # boolean where the caller decides what counts as done by looking at
          # the record rather than the result.
          def bulk_succeeded?(outcome)
            outcome.respond_to?(:success?) ? outcome.success? : !!outcome
          end

          # Inbound ids are a mix of prefixed (`prod_…`) and raw.
          #
          # Decoded through the model rather than `PrefixedId` directly, so the
          # prefix class is checked: a `variant_…` id decodes to a bare integer
          # that would otherwise match whichever product happens to carry it.
          # A mismatched prefix drops out and matches nothing, which is what a
          # mistyped id should do. Raw ids pass through for callers that send
          # them.
          def decode_bulk_ids(ids)
            Array(ids).filter_map do |id|
              next id unless Spree::PrefixedId.prefixed_id?(id)

              model_class.decode_own_prefixed_id(id)
            end
          end

          # Named apart from the base class's own resource lookup: overriding
          # that one changes every action, and these three are the only ones
          # that move a status.
          def set_status_resource
            @resource = find_resource
            # A status move is a change to the product, so it needs the write
            # key rather than one of its own — a read-only seller role cannot
            # submit, take down or archive.
            authorize!(:update, @resource)
          end

          def run_status_workflow(workflow, **arguments)
            result = workflow.call(product: @resource, **arguments)

            if result.success?
              render json: serialize_resource(@resource.reload)
            else
              render_service_error(@resource.errors.presence || result.error)
            end
          end
        end
      end
    end
  end
end
