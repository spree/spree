module Spree
  module Api
    module V3
      module Seller
        # A seller's offers — the rows they list against the marketplace's
        # own master-catalog products
        # (docs/plans/6.0-seller-master-catalog-listings.md).
        #
        # Rooted in `current_seller.variants`, which because of the model's
        # normalizer is exactly this seller's rows on master products: a
        # variant on a product the seller owns outright keeps its own seller
        # column blank and is edited through the products endpoint instead.
        # A rival's row on the same product is a 404, not a 403.
        #
        # This is why a seller is never handed a whole-product `variants:`
        # payload on a master: that setter is full replacement, so a narrowed
        # read plus a full write would destroy every other seller's rows
        # (docs/plans/6.0-multi-vendor-marketplace.md, Decision 11).
        class VariantsController < Seller::ResourceController
          include Spree::Api::V3::Seller::CatalogParams
          include Spree::Api::V3::StatusActions

          scoped_resource :products

          # No `seller_id`: the row carries the seller from the scope it was
          # built in. No `status`: an offer moves through the member actions,
          # so a decision always records who made it. No `tax_category_id` or
          # `position`: tax is marketplace configuration, and the order of a
          # shared product's rows is the operator's.
          request_params :offer do |body|
            body.attribute :sku, :string
            body.attribute :barcode, :string
            body.attribute :cost_price, :decimal, nullable: true
            body.attribute :cost_currency, :currency
            body.attribute :weight, :number, nullable: true
            body.attribute :height, :number, nullable: true
            body.attribute :width, :number, nullable: true
            body.attribute :depth, :number, nullable: true
            body.attribute :weight_unit, :weight_unit, nullable: true
            body.attribute :dimensions_unit, :dimension_unit, nullable: true
            body.attribute :hs_code, :string
            body.attribute :customs_description, :string
            body.attribute :country_of_origin, :country
            body.attribute :minimum_order_quantity, :integer, nullable: true
            body.attribute :order_multiple, :integer, nullable: true
            body.attribute :purchase_unit, :string, nullable: true, choices: Spree::Variant::PURCHASE_UNITS
            body.attribute :units_per_carton, :integer, nullable: true
            body.attribute :track_inventory, :boolean
            body.attribute :preorderable, :boolean
            body.attribute :preorder_ships_at, :datetime, nullable: true
            body.attribute :backorder_limit, :integer, nullable: true
            body.attribute :delivery_profile_id, :id,
                           nullable: true,
                           description: "Which of the marketplace's delivery profiles this offer ships under. " \
                                        'Blank ships it the way the master product does.'
            body.attribute :metadata, :hash
            body.attribute :options, :array,
                           of: Spree::Api::V3::VariantOptionRequestSchema,
                           description: 'One entry per option type the master product is sold by, each naming a value ' \
                                        'that option type already defines. A missing axis or an unknown value is refused ' \
                                        'with a 422. On update, omit `options` or send an empty list to leave them ' \
                                        'untouched; a list that leaves out an axis is refused.'
            body.attribute :prices, :array,
                           of: Spree::Api::V3::Seller::PriceRequestSchema,
                           description: 'The base price in each currency. Replaces the whole set: a currency left out ' \
                                        'loses its price, so resend every price to keep. Omit `prices` to leave them ' \
                                        'unchanged; an empty list removes them all.'
            body.attribute :stock_levels, :array,
                           of: Spree::Api::V3::StockLevelRequestSchema,
                           description: "Stock per location, at this seller's own locations only. A location that is " \
                                        "not this seller's is refused with a 404 and nothing is written."
          end

          before_action :set_status_resource, only: [:submit, :draft, :archive]
          before_action :validate_offer_payload, only: [:create, :update]
          before_action :refuse_duplicate_restore, only: :draft

          # PATCH /api/v3/seller/variants/:id/submit
          #
          # Asking the marketplace to put this offer on sale.
          def submit
            run_status_workflow(Spree.variant_propose_workflow,
                                submitted_by: try_spree_current_user)
          end

          # PATCH /api/v3/seller/variants/:id/draft
          #
          # Taking an offer back down while it is worked on. Withdrawing your
          # own offer is not a review decision, so it needs nobody's approval.
          def draft
            run_status_workflow(Spree.variant_draft_workflow)
          end

          # PATCH /api/v3/seller/variants/:id/archive
          def archive
            run_status_workflow(Spree.variant_archive_workflow)
          end

          protected

          def model_class
            Spree::Variant
          end

          def serializer_class
            Spree.api.seller_variant_serializer
          end

          # `Seller#variants` — every offer this seller holds, across products.
          def seller_association
            :variants
          end

          # Set only on the nested routes, where the master product is named
          # in the path. Resolved through the same three-way narrowing the
          # catalog endpoint applies, so a seller cannot list against a
          # product that is closed, inactive, or another seller's.
          def set_parent
            return if params[:master_product_id].blank?

            @parent = current_store.products.active.for_seller(nil).open_to_sellers.
                      includes(option_types: :option_values).
                      find_by_prefix_id!(params[:master_product_id])
          end

          # Tenancy stays the seller's even with a parent: the base class
          # would read the parent's whole variants collection, which on a
          # master product is every seller's.
          def scope
            base = current_seller.variants
            base = base.where(product_id: @parent.id) if @parent.present?
            base = base.includes(scope_includes) if scope_includes.any?
            base.preload_associations_lazily
          end

          def resource_scope
            scope
          end

          def scope_includes
            [
              :prices, :submissions,
              { product: { option_types: :option_values } },
              { option_values: :option_type },
              # Reservations too: `in_stock` and `total_on_hand` subtract them
              # per row, which would otherwise be one query per offer.
              { stock_levels: [:stock_location, :active_stock_reservations] }
            ]
          end

          def create_workflow
            Spree.variant_create_workflow
          end

          def update_workflow
            Spree.variant_update_workflow
          end

          # The workflow builds the row through the product, which would leave
          # it unowned. The seller and the opening status are set here instead,
          # so an offer is this seller's and starts as a draft whatever the
          # payload claims.
          def create_workflow_arguments
            {
              product: @parent,
              attributes: permitted_params.merge(seller_id: current_seller.id, status: 'draft')
            }
          end

          def permitted_params
            attrs = params.permit(*permitted_attributes)

            # Assigned only when present: writing a nil `prices` or
            # `stock_levels` key reaches the association setter as nil, which
            # raises rather than meaning "leave alone".
            attrs[:prices] = default_price_currencies(attrs[:prices]) if attrs.key?(:prices)
            attrs[:stock_levels] = own_stock_levels(attrs[:stock_levels]) if attrs.key?(:stock_levels)
            attrs[:delivery_profile_id] = own_delivery_profile_id(attrs[:delivery_profile_id]) if attrs.key?(:delivery_profile_id)
            attrs[:options] = @resolved_options if @resolved_options

            attrs
          end

          private

          # An offer's option values are PICKED from what the master product
          # already carries, never created
          # (docs/plans/6.0-seller-master-catalog-listings.md, Decision 7).
          #
          # `Variant#set_option_value` creates an option type when it does not
          # recognise the name — looked up globally, not per store — and
          # creates option values on demand, so an unfiltered payload would
          # let a seller add an axis to the operator's product, or a spelling
          # of "X-Large" to the marketplace's vocabulary that every storefront
          # filter then shows.
          #
          # Every axis must be named and every value must exist. A row missing
          # the condition axis would land in the wrong buy box, so silence is
          # never the answer — each refusal names the axis at fault.
          #
          # @return [Hash, nil] the error to render, or nil when the payload is good
          def resolve_options
            return if params[:options].blank? && action_name == 'update'

            product = @parent || @resource&.product
            return if product.nil?

            provided = Array(params[:options]).index_by { |option| option[:name].to_s.parameterize }
            resolved = []

            product.option_types.includes(:option_values).each do |option_type|
              option = provided.delete(option_type.name)

              return option_error('missing_option_value', option_type: option_type.label) if option.blank? || option[:value].blank?

              value = option_type.option_values.detect do |candidate|
                candidate.name == option[:value].to_s.parameterize
              end
              return option_error('unknown_option_value', option_type: option_type.label, value: option[:value]) if value.nil?

              resolved << { name: option_type.name, value: value.name }
            end

            return option_error('unknown_option_type', option_type: provided.keys.first) if provided.any?

            @resolved_options = resolved
            nil
          end

          def option_error(code, **interpolations)
            {
              code: code,
              message: I18n.t("spree.api.offers.#{code}", **interpolations),
              status: :unprocessable_content
            }
          end

          # One offer per seller per option combination: a second row with the
          # same values would give a seller two competing entries in the same
          # buy box, and nothing could choose between them. Refused here rather
          # than on the model, because a first-party catalog may legitimately
          # carry duplicate combinations today
          # (docs/plans/6.0-seller-master-catalog-listings.md, Decision 8).
          #
          # Checked before the write, not enforced by the database: the
          # combination lives in `spree_option_value_variants`, so no unique
          # index on `spree_variants` can express it. Two simultaneous creates
          # of the same combination can therefore both pass. The window is
          # small and the outcome is cosmetic — a seller sees their own offer
          # twice and deletes one — so it is left as a check rather than
          # given a lock table; a marketplace that needs the guarantee wants
          # a uniqueness row keyed on the resolved combination.
          #
          # @return [Hash, nil]
          def refuse_duplicate_combination
            product = @parent || @resource&.product
            return if product.nil? || @resolved_options.nil?

            wanted = @resolved_options.map { |option| [option[:name], option[:value]] }.sort

            # Archived rows do not count: a seller who took an offer down must
            # be able to list that combination again, and the panel offers no
            # way back from `archived`.
            #
            # A NULL status counts as live. SQL calls NULL unknown rather
            # than unequal, so both `where.not(status: 'archived')` and a
            # positive list silently drop rows written before
            # `spree:upgrade:backfill_variant_statuses` ran — and dropping
            # them lets a seller list the same combination twice.
            duplicate = current_seller.variants.where(product_id: product.id).
                        where.not(id: @resource&.id).
                        where(status: Spree::Variant::UNARCHIVED_STATUSES).
                        includes(option_values: :option_type).
                        any? { |variant| option_signature(variant) == wanted }

            return unless duplicate

            {
              code: 'duplicate_offer',
              message: I18n.t('spree.api.offers.duplicate_offer'),
              status: :unprocessable_content
            }
          end

          def option_signature(variant)
            variant.option_values.map { |value| [value.option_type.name, value.name] }.sort
          end

          # Both checks run before the workflow, so a refusal never leaves a
          # half-written row behind.
          def validate_offer_payload
            error = resolve_options || refuse_duplicate_combination
            return if error.nil?

            render_error(**error)
          end

          # Archived rows are left out of the duplicate check so a seller can
          # list that combination again, which means bringing an archived row
          # back is the one move that can make a second live row. It is
          # checked against the row's own option values.
          def refuse_duplicate_restore
            return unless @resource.archived?

            @resolved_options = @resource.option_values.includes(:option_type).map do |value|
              { name: value.option_type.name, value: value.name }
            end
            error = refuse_duplicate_combination
            render_error(**error) if error
          end
        end
      end
    end
  end
end
