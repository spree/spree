module Spree
  module Api
    module V3
      class CatalogProductSerializer < BaseSerializer
        typelize catalog_id: [:string, nullable: true],
                 product_id: [:string, nullable: true]

        attribute :catalog_id do |catalog_product|
          Spree::Catalog.prefixed_id_for(catalog_product.catalog_id)
        end

        attribute :product_id do |catalog_product|
          Spree::Product.prefixed_id_for(catalog_product.product_id)
        end
      end
    end
  end
end
