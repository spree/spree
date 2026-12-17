module Spree
  module ImportSchemas
    # One row per variant per location. A row with no SKU names its variant by
    # the product's slug and its option values, so neither column is required
    # on its own; the row processor asks for one of them per row.
    class StockLevels < Spree::ImportSchema
      FIELDS = [
        { name: 'sku', label: 'SKU' },
        { name: 'stock_location', label: 'Stock Location', required: true },
        { name: 'count_on_hand', label: 'Count on Hand', required: true },
        { name: 'backorderable', label: 'Backorderable' },
        { name: 'slug', label: 'Slug' },
        { name: 'option1_value', label: 'Option 1 Value' },
        { name: 'option2_value', label: 'Option 2 Value' },
        { name: 'option3_value', label: 'Option 3 Value' }
      ].freeze
    end
  end
end
