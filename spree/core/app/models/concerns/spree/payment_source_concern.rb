module Spree
  module PaymentSourceConcern
    extend ActiveSupport::Concern

    included do
      before_destroy :cleanup_payments_on_incomplete_orders
      after_destroy_commit :remove_from_payment_provider
    end

    # Takes the source off its customer's saved payment methods. A card is soft
    # deleted; any other source is kept and loses its customer, so the payments
    # made with it still say what they were paid with. Either way the payments
    # on unplaced orders are invalidated or voided at once, and the payment
    # method is asked to remove it at the provider in the background.
    def remove_from_customer!
      return destroy! if self.class.paranoid?

      transaction do
        cleanup_payments_on_incomplete_orders
        update!(customer: nil)
      end
      remove_from_payment_provider
    end

    # Available actions for the payment source.
    # @return [Array<String>]
    def actions
      %w{capture void credit}
    end

    # Indicates whether its possible to capture the payment
    # @param payment [Spree::Payment]
    # @return [Boolean]
    def can_capture?(payment)
      payment.pending? || payment.checkout?
    end

    # Indicates whether its possible to void the payment.
    # @param payment [Spree::Payment]
    # @return [Boolean]
    def can_void?(payment)
      !payment.failed? && !payment.void?
    end

    # Indicates whether its possible to credit the payment.  Note that most gateways require that the
    # payment be settled first which generally happens within 12-24 hours of the transaction.
    # @param payment [Spree::Payment]
    # @return [Boolean]
    def can_credit?(payment)
      payment.completed? && payment.credit_allowed > 0
    end

    # Whether a pending payment from this source is money the provider holds,
    # as a card authorization is. A source paid by transfer returns false
    # until the money arrives and the payment completes.
    # @return [Boolean]
    def holds_funds?
      true
    end

    # Returns true if the payment source has a payment profile.
    # @return [Boolean]
    def has_payment_profile?
      gateway_customer_profile_id.present? || gateway_payment_profile_id.present?
    end

    private

    # Invalidates checkout-state payments and voids the others on orders not
    # yet placed. Skips payments whose payment_method was already nullified
    # (e.g. when the payment method itself is being destroyed).
    def cleanup_payments_on_incomplete_orders
      incomplete_payments = Spree::Payment.valid
                                          .where(source: self)
                                          .where.not(payment_method_id: nil)
                                          .joins(:order)
                                          .merge(Spree::Order.incomplete)

      incomplete_payments.checkout.find_each(&:invalidate!)
      incomplete_payments.where.not(status: :checkout).find_each(&:void!)
    end

    def remove_from_payment_provider
      Spree::Payments::RemoveSavedCardJob.perform_later(id, self.class.base_class.name) if has_payment_profile?
    end
  end
end
