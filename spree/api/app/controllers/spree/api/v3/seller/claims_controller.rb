module Spree
  module Api
    module V3
      module Seller
        # Every claim on this seller's orders.
        class ClaimsController < PostSaleController
          protected

          def model_class
            Spree::Claim
          end

          def serializer_class
            Spree.api.seller_claim_serializer
          end

          def collection_includes
            [:order, :reason, { claim_line_items: [:variant, :line_item, :replacement_variant] }]
          end
        end
      end
    end
  end
end
