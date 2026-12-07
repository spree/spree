# Used by Prioritizer to adjust item quantities
# see prioritizer_spec for use cases
module Spree
  module Stock
    class Adjuster
      attr_accessor :required_quantity, :received_quantity, :backorder_package,
                    :backorder_item, :backorder_capacity

      def initialize(inventory_unit)
        self.required_quantity = inventory_unit.required_quantity
        self.backorder_package = nil
        self.backorder_item = nil
        self.backorder_capacity = 0
        self.received_quantity = 0
      end

      def adjust(package_to_adjust, item)
        if fulfilled?
          package_to_adjust.remove_item item
        elsif item.backordered?
          # We only use the first backorder item to fill backorders
          # as the items/packages are processed in priority order
          if backorder_package.nil?
            self.backorder_package = package_to_adjust
            self.backorder_item = item
            self.backorder_capacity = item.quantity
          else
            # A splitter can cut one location's backorder into several items;
            # the first one takes them all, up to what that location packed.
            self.backorder_capacity += item.quantity if package_to_adjust.stock_location == backorder_package.stock_location
            package_to_adjust.remove_item item
          end
          # Stock on hand at an earlier origin may already cover part of the unit.
          update_backorder
        else
          if item.quantity >= remaining_quantity
            item.quantity = remaining_quantity
          end
          self.received_quantity += item.quantity
          update_backorder
        end
      end

      def update_backorder
        return if backorder_package.nil?

        if fulfilled?
          backorder_package.remove_item backorder_item
        elsif backorder_item.present?
          # Never past what was packed there: the packer caps a backorder at
          # the variant's backorder limit for that location.
          backorder_item.quantity = [remaining_quantity, backorder_capacity].min
        end
      end

      def fulfilled?
        remaining_quantity.zero?
      end

      def remaining_quantity
        required_quantity - received_quantity
      end
    end
  end
end
