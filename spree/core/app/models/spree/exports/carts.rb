module Spree
  module Exports
    # Carts that never became an order, active and abandoned, with each one's
    # status — what a merchant follows up. A completed cart is never in the
    # file, whatever the filters or record selection ask for: it is reached
    # through its order.
    class Carts < Spree::Export
      # A cart is order data, read with the orders permission.
      def self.required_scope
        :orders
      end

      def scope
        super.incomplete
      end

      def deduplicate_records?
        true
      end

      def scope_includes
        [:customer, :bill_address, :ship_address]
      end

      def csv_headers
        Spree::CSV::CartPresenter::HEADERS
      end
    end
  end
end
