module Spree
  module Imports
    class Customers < Spree::Import
      def row_processor_class
        Spree::Imports::RowProcessors::Customer
      end

      def scan_class
        Spree::Imports::FileScans::Customers
      end
    end
  end
end
