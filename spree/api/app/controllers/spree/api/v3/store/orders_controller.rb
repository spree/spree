module Spree
  module Api
    module V3
      module Store
        class OrdersController < Store::BaseController
          include Spree::Api::V3::PurchaseSerialization
          include Spree::Api::V3::Store::PurchaseLookup

          # GET /api/v3/store/orders/:id
          # Single order lookup — accessible via order token (guests) or JWT (authenticated users)
          before_action :find_order!

          # Completed orders are receipts.
          renders_receipts!

          def show
            render json: serializer_class.new(@order, params: serializer_params).to_h
          end

          private

          def find_order!
            @order = find_purchase!(params[:id], orders: scope, groups: group_scope)
          end

          # Preloaded lazily, which `collection` would do for a list: this
          # controller loads through `find_order!`, so it asks for it itself.
          # Every association the serializer walks — items, parcels, their
          # rates and discounts — is then fetched once for all the rows that
          # need it, rather than once per row.
          def scope
            storefront_access_policy.
              scope(current_store.orders.complete, token: order_token).
              preload_associations_lazily
          end

          # A group renders every child through the order serializer, so this
          # matters most here: without it each seller in the checkout adds its
          # own round of queries for the same associations.
          def group_scope
            storefront_access_policy.
              scope(current_store.order_groups, token: order_token).
              preload_associations_lazily
          end

          def serializer_class
            purchase_serializer_for(@order)
          end

          # The order page is where a customer decides to send something back,
          # so it alone pays for working out what may still come back.
          def serializer_params
            super.merge(returnability: true)
          end
        end
      end
    end
  end
end
