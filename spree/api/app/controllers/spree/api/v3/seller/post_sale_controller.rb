module Spree
  module Api
    module V3
      module Seller
        # What is open across all of this seller's orders: the shared half of
        # the returns, exchanges and claims lists. Read-only by route, because
        # opening one and moving it along stay under the order it belongs to.
        #
        # Rooted in the seller's own orders, minus drafts, so a record on
        # somebody else's order is never listed.
        class PostSaleController < Seller::ResourceController
          scoped_resource :orders

          protected

          def scope
            model_class.where(order_id: current_seller_orders.select(:id)).preload_associations_lazily
          end
        end
      end
    end
  end
end
