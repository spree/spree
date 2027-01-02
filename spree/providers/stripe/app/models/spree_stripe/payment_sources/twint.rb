module SpreeStripe
  module PaymentSources
    class Twint < ::Spree::PaymentSource
      def actions
        %w[credit]
      end

      def self.display_name
        'TWINT'
      end
    end
  end
end
