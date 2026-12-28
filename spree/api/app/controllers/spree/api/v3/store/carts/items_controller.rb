module Spree
  module Api
    module V3
      module Store
        module Carts
          class ItemsController < Store::BaseController
            include Spree::Api::V3::CartResolvable
            include Spree::Api::V3::OrderLock

            accepts_customer_grant 'dev.ucp.shopping.cart:manage', only: %i[create update destroy]

            before_action :find_cart!

            request_params 'AddLineItemParams', action: :create do |body|
              body.attribute :variant_id, :id, required: true, example: 'variant_abc123'
              body.attribute :quantity, :integer, example: 2, description: 'Defaults to 1.'
              body.attribute :metadata, :hash,
                example: { gift_message: 'Happy Birthday!' },
                description: 'Write-only key-value metadata.'
              body.attribute :options, :hash, description: 'Values for line item attributes an extension adds.'
              body.attribute :custom_fields, :array, of: Spree::Api::V3::Store::CustomFieldValueRequestSchema, description: <<~TEXT.squish
                Values for the fields customers fill in when buying this product, listed on the product with
                `expand=line_item_fields`. An item joins a line of the same variant only when that line holds the same
                values; otherwise it is a line of its own. A key the product does not take is refused.
              TEXT
              body.attribute :recipient, :object,
                             shape: Spree::Api::V3::Store::GiftCardRecipientRequestSchema,
                             description: 'Who a gift card is for; only accepted when the variant is a gift card. ' \
                                          'Without it the card is emailed to the order email. Adding the same ' \
                                          'denomination for a different recipient creates a separate line.'
            end

            request_params 'UpdateLineItemParams', action: :update do |body|
              body.attribute :quantity, :integer, example: 5, description: 'At least 1. Remove an item with DELETE.'
              body.attribute :metadata, :hash,
                example: { engraving: 'J.D.' },
                description: 'Write-only key-value metadata, merged with what the line item has.'
              body.attribute :custom_fields, :array, of: Spree::Api::V3::Store::CustomFieldValueRequestSchema, description: <<~TEXT.squish
                Values for the fields customers fill in when buying this product, changed on this line. Blank removes a
                value; fields not named keep theirs. A key the product does not take is refused.
              TEXT
              body.attribute :recipient, :object,
                             shape: Spree::Api::V3::Store::GiftCardRecipientRequestSchema,
                             description: 'Replaces who a gift card line is for. Only accepted on a gift card line.'
            end

            # POST  /api/v3/store/carts/:cart_id/items
            def create
              with_order_lock do
                result = Spree.cart_add_item_workflow.call(
                  cart: @cart,
                  variant: variant,
                  quantity: permitted_params[:quantity] || 1,
                  metadata: permitted_params[:metadata] || {},
                  options: item_options,
                  recipient: permitted_params[:recipient]&.to_h,
                  **custom_field_arguments
                )

                if result.success?
                  sweep_unavailable_coupon_code!
                  render_cart(status: :created)
                else
                  render_result_error(result)
                end
              end
            end

            # PATCH  /api/v3/store/carts/:cart_id/items/:id
            def update
              with_order_lock do
                @line_item = @cart.line_items.find_by_prefix_id!(params[:id])

                # Zero and negatives remove the row in the upsert vocabulary,
                # but this endpoint documents `quantity >= 1` and DELETE is
                # how a client removes an item. Deleting on a PATCH the
                # schema forbids would be a surprising 200.
                if permitted_params[:quantity].present? && permitted_params[:quantity].to_i < 1
                  return render_error(
                    code: ERROR_CODES[:invalid_quantity],
                    message: I18n.t('spree.cart_line_item.quantity_must_be_positive'),
                    status: :unprocessable_content
                  )
                end

                # Checked before anything is written, so a refused request
                # never leaves a new recipient behind.
                recipient = permitted_params[:recipient].present? ? @line_item.stage_gift_card_recipient(permitted_params[:recipient].to_h) : nil
                return render_validation_error(recipient.errors) if recipient&.invalid?

                result = nil
                # A savepoint, so a refused quantity takes the line's new
                # metadata and custom fields back with it.
                ActiveRecord::Base.transaction(requires_new: true) do
                  # The quantity first, so the line's own save below checks
                  # stock at the quantity asked for.
                  if permitted_params[:quantity].present?
                    result = Spree.cart_upsert_items_workflow.call(
                      cart: @cart, items: [{ line_item_id: @line_item.id, quantity: permitted_params[:quantity] }]
                    )
                    raise ActiveRecord::Rollback if result.failure?

                    @line_item.reload
                  end

                  # Metadata and custom fields change the line in place, and a
                  # refused field is reported on the line whether or not a
                  # quantity came with it.
                  @line_item.metadata = @line_item.metadata.merge(permitted_params[:metadata].to_h) if permitted_params[:metadata].present?
                  @line_item.storefront_custom_field_values = permitted_params[:custom_fields] if permitted_params[:custom_fields].present?
                  needs_save = @line_item.changed? || permitted_params[:custom_fields].present?
                  raise ActiveRecord::Rollback if needs_save && !@line_item.save

                  # A validate handler can turn the quantity down as a warning;
                  # the recipient goes with the change, or not at all.
                  declined = result && Array(@cart.warnings).any? { |warning| warning.with_indifferent_access[:item_index].to_i.zero? }
                  recipient&.save! unless declined
                end

                return render_validation_error(@line_item.errors) if @line_item.errors.any?
                return render_result_error(result) if result&.failure?

                sweep_unavailable_coupon_code!
                render_cart
              end
            end

            # DELETE  /api/v3/store/carts/:cart_id/items/:id
            def destroy
              with_order_lock do
                @line_item = @cart.line_items.find_by_prefix_id!(params[:id])

                result = Spree.cart_upsert_items_workflow.call(
                  cart: @cart,
                  items: [{ line_item_id: @line_item.id, quantity: 0 }]
                )

                if result.success?
                  sweep_unavailable_coupon_code!
                  render_cart
                else
                  render_result_error(result)
                end
              end
            end

            private

            def variant
              @variant ||= @cart.orderable_variants.find_by_prefix_id!(permitted_params[:variant_id])
            end

            # Passed only when sent, so an add-item workflow an app swapped in
            # without the keyword keeps working for every other request.
            def custom_field_arguments
              permitted_params[:custom_fields].present? ? { custom_fields: permitted_params[:custom_fields] } : {}
            end

            # Extension attributes ride in `options`, which is how AddItem
            # forwards per-line-item values onto the record. Only those reach
            # it: anything else in `options` is internal to AddItem (the
            # fulfillment an admin pins a line to) and not the shopper's to set.
            def item_options
              keys = Spree::LineItem.additional_permitted_attributes.flat_map { |a| a.is_a?(Hash) ? a.keys : a }.map(&:to_s)

              (permitted_params[:options] || {}).to_h.slice(*keys).
                merge(permitted_params.to_h.slice(*keys)).
                symbolize_keys
            end

            def permitted_params
              params.permit(*declared_permitted_attributes, *Spree::LineItem.additional_permitted_attributes)
            end
          end
        end
      end
    end
  end
end
