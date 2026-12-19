module Spree
  module Imports
    # Catalogs with their products and fixed prices, one row per variant.
    # Rows sharing a catalog name are one catalog, created inactive with a
    # price list of its own.
    class Catalogs < Spree::Import
      def row_processor_class
        Spree::Imports::RowProcessors::Catalog
      end

      def group_column
        'catalog'
      end

      # Catalogs and price lists are gated by the products scope family, like
      # their own endpoints.
      def self.required_scope
        :products
      end
    end
  end
end
