module Spree
  module Payments
    # Asks a removed card's or payment source's payment method to remove it at
    # the provider too, outside the request that removed it
    # (see Spree::PaymentMethod#remove_payment_source).
    class RemoveSavedCardJob < Spree::BaseJob
      # Safe to ask again, so a brief outage does not leave the source at the provider.
      retry_on StandardError, wait: :polynomially_longer, attempts: 5

      def perform(source_id, source_type = 'Spree::CreditCard')
        source = find_source(source_id, source_type)
        return if source.nil?

        # Deleting a payment method removes its saved cards, so it may be deleted too.
        payment_method = Spree::PaymentMethod.with_deleted.find_by(id: source.payment_method_id)
        payment_method&.remove_payment_source(source)
      end

      private

      def find_source(source_id, source_type)
        case source_type
        when 'Spree::CreditCard' then Spree::CreditCard.with_deleted.find_by(id: source_id)
        when 'Spree::PaymentSource' then Spree::PaymentSource.find_by(id: source_id)
        end
      end
    end
  end
end
