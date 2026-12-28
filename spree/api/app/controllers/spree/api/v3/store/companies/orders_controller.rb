module Spree
  module Api
    module V3
      module Store
        module Companies
          # Completed purchases across the node's subtree: everyone's with
          # `read_company_orders`, the caller's own otherwise.
          class OrdersController < BaseController
            protected

            def model_class
              Spree::Order
            end

            def serializer_class
              Spree.api.order_serializer
            end

            def scope
              storefront_access_policy.company_orders_scope(
                @parent,
                current_store.orders.complete.where(company_id: @parent.self_and_descendants.select(:id))
              )
            end

            # These are other members' orders: gift card codes and download
            # links are the buyer's credentials, not the company's.
            def serializer_params
              super.merge(hide_credentials: true)
            end
          end
        end
      end
    end
  end
end
