module Spree
  module Emails
    # A unit going back in an exchange, at the share of what was paid for it.
    class ExchangedItemSerializer < ReturnedItemSerializer
      private

      def purchased_variant(item)
        item.original_variant || item.line_item.variant
      end
    end
  end
end
