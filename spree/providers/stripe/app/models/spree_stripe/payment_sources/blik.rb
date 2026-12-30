module SpreeStripe
  module PaymentSources
    class Blik < ::Spree::PaymentSource
      def actions
        %w[credit]
      end

      def self.display_name
        'BLIK'
      end
    end
  end
end
