module Spree
  module Purchase
    # Finding a line item by the variant it sells, shared by Spree::Cart and
    # Spree::Order. Promotions and the coupon handler reach for these on
    # whichever of the two they were handed, so both have to answer.
    module LineItemLookup
      # @param variant [Spree::Variant]
      # @param options [Hash] passed to the line item comparison service
      # @return [Integer] units of the variant already on this purchase, over
      #   every line of it (customer input keeps lines of one variant apart)
      def quantity_of(variant, options = {})
        line_items.select do |line_item|
          line_item.variant_id == variant.id &&
            Spree.cart_compare_line_items_service.new.call(order: self, line_item: line_item, options: options).value
        end.sum(&:quantity)
      end

      # Units of a variant over this purchase's lines, for the stock checks and
      # quantity rules that count the variant rather than the line. Reads lines
      # already loaded, or sums them in one query.
      #
      # @param variant_id [Integer]
      # @param except [Spree::LineItem, nil] a line to leave out, usually the one being changed
      # @return [Integer]
      def variant_quantity(variant_id, except: nil)
        if line_items.loaded?
          line_items.select { |line_item| line_item.variant_id == variant_id && line_item.persisted? && line_item != except }.sum(&:quantity)
        else
          scope = line_items.where(variant_id: variant_id)
          scope = scope.where.not(id: except.id) if except&.persisted?
          scope.sum(:quantity).to_i
        end
      end

      # @param variant [Spree::Variant]
      # @param options [Hash] passed to the line item comparison service
      # @return [Spree::LineItem, nil]
      def find_line_item_by_variant(variant, options = {})
        line_items.detect do |line_item|
          line_item.variant_id == variant.id &&
            Spree.cart_compare_line_items_service.new.call(order: self, line_item: line_item, options: options).value
        end
      end
    end
  end
end
