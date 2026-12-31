module Spree
  module Api
    module V3
      module Seller
        # Every exchange on this seller's orders.
        class ExchangesController < PostSaleController
          protected

          def model_class
            Spree::Exchange
          end

          def serializer_class
            Spree.api.seller_exchange_serializer
          end

          def collection_includes
            [:order, :reason, :stock_location, { exchange_line_items: [:original_variant, :line_item, { new_variant: :prices }] }]
          end
        end
      end
    end
  end
end
