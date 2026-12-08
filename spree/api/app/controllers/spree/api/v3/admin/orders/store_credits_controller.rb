module Spree
  module Api
    module V3
      module Admin
        module Orders
          class StoreCreditsController < BaseController
            # The order is what this endpoint serves, so `orders` leads; the
            # credit it spends is the customer's, so it needs that key too.
            scoped_resource :orders, also: :store_credits

            skip_before_action :set_resource, raise: false

            request_params 'StoreCreditApplyParams' do |body|
              body.attribute :amount, :decimal,
                description: "Defaults to the customer's available store credit, up to the order total."
            end

            # POST /api/v3/admin/orders/:order_id/store_credits
            #
            # When `amount` is omitted, applies the customer's available store
            # credit up to the order total.
            def create
              authorize!(:update, Spree::StoreCredit)

              with_order_lock do
                result = Spree.store_credit_apply_service.call(
                  order: @parent,
                  amount: money_param(:amount, @parent.currency)
                )

                if result.success?
                  render json: serialize_resource(result.value), status: :created
                else
                  render_service_error(result.error)
                end
              end
            end

            # DELETE /api/v3/admin/orders/:order_id/store_credits
            def destroy
              authorize!(:update, Spree::StoreCredit)

              with_order_lock do
                result = Spree.store_credit_remove_service.call(order: @parent)

                if result.success?
                  head :no_content
                else
                  render_service_error(result.error)
                end
              end
            end

            protected

            def model_class
              Spree::Order
            end

            def serializer_class
              Spree.api.admin_order_serializer
            end
          end
        end
      end
    end
  end
end
