module Spree
  module ImportSchemas
    # One row per variant; rows sharing a catalog name are one catalog.
    class Catalogs < Spree::ImportSchema
      FIELDS = [
        { name: 'catalog', label: 'Catalog', required: true },
        { name: 'sku', label: 'SKU', required: true },
        { name: 'price', label: 'Price', required: true },
        { name: 'compare_at_price', label: 'Compare at Price' },
        { name: 'currency', label: 'Currency' },
        { name: 'published', label: 'Published' }
      ].freeze
    end
  end
end
