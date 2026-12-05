module Spree
  module PaymentSourceConcern
    extend ActiveSupport::Concern

    included do
      after_destroy_commit :remove_from_payment_provider
    end

    # Takes the source off its customer's saved payment methods. A card is soft
    # deleted; any other source is kept and loses its customer, so the payments
    # made with it still say what they were paid with. Either way the payments
    # on unplaced orders are invalidated or voided, and the payment method is
    # asked to remove it at the provider, in the background.
    def remove_from_customer!
      if self.class.paranoid?
        destroy!
      else
        update!(customer: nil)
        remove_from_payment_provider
      end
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

    # Returns true if the payment source has a payment profile.
    # @return [Boolean]
    def has_payment_profile?
      gateway_customer_profile_id.present? || gateway_payment_profile_id.present?
    end

    private

    def remove_from_payment_provider
      Spree::Payments::RemoveSavedCardJob.perform_later(id, self.class.base_class.name)
    end
  end
end
