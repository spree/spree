module Spree
  module Api
    module V3
      module Seller
        # A marketplace product as a seller browsing the shared catalog sees
        # it: the storefront's shape, so a seller compares the offers on it
        # without seeing a rival's costs or warehouses. A class of its own so
        # the Seller SDK and reference name it apart from the seller's own
        # `Product`, which carries fields this payload never sends.
        class MasterProductSerializer < V3::ProductSerializer
        end
      end
    end
  end
end
