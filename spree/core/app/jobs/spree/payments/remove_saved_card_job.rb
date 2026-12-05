module Spree
  module Payments
    # Asks a removed card's payment method to remove it at the provider too,
    # outside the buyer's request (see Spree::PaymentMethod#remove_payment_source).
    # A saved Spree::PaymentSource taken off its customer is passed with its type.
    class RemoveSavedCardJob < Spree::BaseJob
      # Safe to ask again, so a brief outage does not leave the card at the provider.
      retry_on StandardError, wait: :polynomially_longer, attempts: 5

      def perform(source_id, source_type = 'Spree::CreditCard')
        source = if source_type == 'Spree::CreditCard'
                   Spree::CreditCard.with_deleted.find_by(id: source_id)
                 else
                   Spree::PaymentSource.find_by(id: source_id)
                 end
        return if source.nil?

        # Deleting a payment method removes its saved cards, so it may be deleted too.
        payment_method = Spree::PaymentMethod.with_deleted.find_by(id: source.payment_method_id)
        payment_method&.remove_payment_source(source)
      end
    end
  end
end
