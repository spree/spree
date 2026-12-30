module SpreeStripe
  module PaymentSources
    class Eps < ::Spree::PaymentSource
      def actions
        %w[credit]
      end

      def self.display_name
        'EPS'
      end
    end
  end
end
