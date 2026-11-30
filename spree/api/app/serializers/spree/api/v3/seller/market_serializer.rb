module Spree
  module Api
    module V3
      module Seller
        class MarketSerializer < V3::MarketSerializer
          _attributes.delete(:country_isos)

          many :countries,
               resource: proc { Spree.api.seller_country_serializer },
               if: proc { expand?(:countries) }
        end
      end
    end
  end
end
