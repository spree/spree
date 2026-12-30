module Spree
  module Api
    module V3
      module Store
        module Companies
          # Completed purchases across the node's subtree: everyone's with
          # `read_company_orders`, the caller's own otherwise. The list holds
          # one row per order, so a checkout split between sellers has a row
          # for each; asked for by its cart or group id, it is the group.
          class OrdersController < BaseController
            include Spree::Api::V3::PurchaseSerialization
            include Spree::Api::V3::Store::PurchaseLookup
            include Spree::Api::V3::Store::CompanyOrders

            renders_receipts!

            protected

            def model_class
              Spree::Order
            end

            def serializer_class
              purchase_serializer_for(@resource)
            end

            def scope
              company_orders
            end

            def find_resource
              purchase = find_purchase!(params[:id], orders: scope.preload_associations_lazily,
                                                     groups: current_store.order_groups.preload_associations_lazily)
              purchase_not_found! if purchase.is_a?(Spree::OrderGroup) && !whole_group_readable?(purchase)
              purchase
            end

            private

            # A group shows every order in it, and staff can move one of them
            # to another company or customer afterwards. It also shows its own
            # buyer and payments, which moving the orders leaves unchanged.
            def whole_group_readable?(group)
              return false unless storefront_access_policy.permitted?(Spree::Company::READ_ORDERS_KEY, on: @company) ||
                                  storefront_access_policy.readable?(group)

              group.orders.any? && group.orders.where.not(id: company_orders.select(:id)).none?
            end
          end
        end
      end
    end
  end
end
