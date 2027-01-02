module SpreeStripe
  module PaymentSources
    class RevolutPay < ::Spree::PaymentSource
      def actions
        %w[credit]
      end

      def self.display_name
        'Revolut Pay'
      end
    end
  end
end
