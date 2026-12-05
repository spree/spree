module Spree
  module Payments
    # Finishes removing a saved card or payment source outside the request that
    # removed it: invalidates or voids the payments on orders not yet placed,
    # then asks its payment method to remove it at the provider too (see
    # Spree::PaymentMethod#remove_payment_source).
    class RemoveSavedCardJob < Spree::BaseJob
      # Safe to run again, so a brief outage does not leave the source at the provider.
      retry_on StandardError, wait: :polynomially_longer, attempts: 5

      def perform(source_id, source_type = 'Spree::CreditCard')
        void_unplaced_payments(source_id, source_type)

        source = find_source(source_id, source_type)
        return unless source&.has_payment_profile?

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

      # Skips payments whose payment method was already nullified, as when the
      # payment method itself is being destroyed.
      def void_unplaced_payments(source_id, source_type)
        payments = Spree::Payment.valid.
                   where(source_type: source_type, source_id: source_id).
                   where.not(payment_method_id: nil).
                   joins(:order).merge(Spree::Order.incomplete)

        payments.checkout.find_each(&:invalidate!)
        payments.where.not(status: :checkout).find_each(&:void!)
      end
    end
  end
end
