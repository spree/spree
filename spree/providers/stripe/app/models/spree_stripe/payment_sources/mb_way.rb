module SpreeStripe
  module PaymentSources
    class MbWay < ::Spree::PaymentSource
      def actions
        %w[credit]
      end

      def self.display_name
        'MB WAY'
      end
    end
  end
end
