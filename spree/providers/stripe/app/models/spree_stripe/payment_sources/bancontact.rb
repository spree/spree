module SpreeStripe
  module PaymentSources
    class Bancontact < ::Spree::PaymentSource
      def actions
        %w[credit]
      end

      def self.display_name
        'Bancontact'
      end
    end
  end
end
