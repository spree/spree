module Spree
  module Imports
    # Stock counts per variant and location. Counts are written absolutely, so
    # a re-import makes Spree match the file.
    class StockLevels < Spree::Import
      def row_processor_class
        Spree::Imports::RowProcessors::StockLevel
      end

      def self.required_scope
        :stock
      end
    end
  end
end
