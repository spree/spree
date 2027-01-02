module Spree
  module Api
    module V3
      module Seller
        # Every return on this seller's orders.
        class ReturnsController < PostSaleController
          protected

          def model_class
            Spree::Return
          end

          def serializer_class
            Spree.api.seller_return_serializer
          end

          def collection_includes
            [:order, :reason, :stock_location, { return_line_items: [:variant, :line_item] }]
          end
        end
      end
    end
  end
end
