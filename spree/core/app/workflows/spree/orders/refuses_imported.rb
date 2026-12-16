module Spree
  module Orders
    # Refuses what may not happen to an imported order. Such an order is
    # history brought over from another platform: staff can refund, cancel and
    # ship it, but returns, exchanges, claims, order edits, invoices and a
    # resent confirmation are refused, with the `order_imported` code.
    module RefusesImported
      # @return [Hash] the failure a refusing workflow returns
      def self.refusal
        { code: :order_imported, message: I18n.t('spree.order_imported') }
      end

      private

      def refuse_imported(order)
        failure(order, Spree::Orders::RefusesImported.refusal) if order&.imported?
      end
    end
  end
end
