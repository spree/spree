module Spree
  module Api
    module V3
      module Store
        module Carts
          class FulfillmentsController < Store::BaseController
            include Spree::Api::V3::CartResolvable
            include Spree::Api::V3::OrderLock

            before_action :find_cart!

            request_params 'UpdateFulfillmentParams', action: :update do |body|
              body.attribute :selected_delivery_rate_id, :id,
                example: 'dr_abc123',
                description: 'The delivery rate to select.'
              body.attribute :pickup_point_external_id, :string,
                description: "For a pickup point delivery method: the provider's id of the point to collect from."
            end

            # PATCH /api/v3/store/carts/:cart_id/fulfillments/:id
            # Selects a delivery rate, and for pickup_point methods a concrete
            # pickup point (validated against the provider, then frozen into
            # pickup_point_data).
            def update
              with_order_lock do
                fulfillment = @cart.fulfillments.find_by_prefix_id!(params[:id])

                # The pickup provider comes from the method behind the selected
                # rate, so the rate is set first. A pickup point it refuses
                # undoes the rate too: the request is answered as an error and
                # leaves the cart as it found it.
                refusal = nil
                fulfillment.class.transaction(requires_new: true) do
                  if permitted_params[:selected_delivery_rate_id].present?
                    fulfillment.selected_delivery_rate_id = permitted_params[:selected_delivery_rate_id]
                  end

                  if permitted_params[:pickup_point_external_id].present?
                    refusal = assign_pickup_point(fulfillment, permitted_params[:pickup_point_external_id])
                    raise ActiveRecord::Rollback if refusal
                  end
                end
                return render_error(**refusal) if refusal

                recalculate

                sweep_unavailable_coupon_code!
                render_cart
              end
            end

            private

            def permitted_params
              params.permit(*declared_permitted_attributes)
            end

            def recalculate
              return if @cart.complete?

              @cart.recalculate_totals!
            rescue StandardError => e
              Rails.error.report(e, context: { order_id: @cart.id }, source: 'spree.checkout')
            ensure
              @cart.reload
            end

            # @return [Hash, nil] the error to render when the point is refused
            def assign_pickup_point(fulfillment, external_id)
              provider = fulfillment.delivery_method&.pickup_point_provider_instance
              if provider.nil?
                return {
                  code: ERROR_CODES[:validation_error],
                  message: I18n.t('spree.errors.messages.no_pickup_point_provider'),
                  status: :unprocessable_content
                }
              end

              point = provider.find_by_external_id(external_id)
              if point.nil?
                return {
                  code: ERROR_CODES[:record_not_found],
                  message: I18n.t('spree.errors.messages.pickup_point_not_found'),
                  status: :not_found
                }
              end

              fulfillment.update!(pickup_point_data: point.to_pickup_point_data)
              nil
            end
          end
        end
      end
    end
  end
end
