module Spree
  module Payments
    # Asks a removed card's payment method to remove it at the provider too,
    # outside the buyer's request (see Spree::PaymentMethod#remove_payment_source).
    class RemoveSavedCardJob < Spree::BaseJob
      # Safe to ask again, so a brief outage does not leave the card at the provider.
      retry_on StandardError, wait: :polynomially_longer, attempts: 5

      def perform(credit_card_id)
        card = Spree::CreditCard.with_deleted.find_by(id: credit_card_id)
        return if card.nil?

        # Deleting a payment method removes its saved cards, so it may be deleted too.
        payment_method = Spree::PaymentMethod.with_deleted.find_by(id: card.payment_method_id)
        payment_method&.remove_payment_source(card)
      end
    end
  end
end
