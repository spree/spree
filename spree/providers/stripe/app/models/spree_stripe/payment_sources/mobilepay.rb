module SpreeStripe
  module PaymentSources
    class Mobilepay < ::Spree::PaymentSource
      def actions
        %w[credit]
      end

      def self.display_name
        'MobilePay'
      end
    end
  end
end
