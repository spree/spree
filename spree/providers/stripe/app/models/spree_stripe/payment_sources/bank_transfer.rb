module SpreeStripe
  module PaymentSources
    class BankTransfer < ::Spree::PaymentSource
      def actions
        %w[credit]
      end

      # A pending transfer is money the customer has yet to send.
      def holds_funds?
        false
      end

      def self.display_name
        I18n.t('spree.bank_transfer')
      end

      def name
        I18n.t('spree.bank_transfer')
      end
    end
  end
end
