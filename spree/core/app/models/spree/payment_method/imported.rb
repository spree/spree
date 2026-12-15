module Spree
  # The method an imported payment is recorded against when it cannot be
  # reached through a store payment method: a provider Spree has no account
  # with, a payment with no usable reference, or an old authorization.
  # Nothing recorded on it ever reaches a payment provider, and a refund
  # against it is recorded only.
  #
  # Created the first time an import needs it, never offered at checkout and
  # left out of the store's list of payment methods.
  class PaymentMethod::Imported < ::Spree::PaymentMethod
    self.accepts_money_amounts = true

    # @param store [Spree::Store]
    # @return [Spree::PaymentMethod::Imported]
    def self.for_store(store)
      find_by(store: store) || create!(
        store: store, name: I18n.t('spree.imported_payment_method'), active: true, storefront_visible: false
      )
    rescue ActiveRecord::RecordInvalid, ActiveRecord::RecordNotUnique
      # Two group jobs can reach the first import's payment together.
      find_by(store: store) || raise
    end

    def source_required?
      false
    end

    def show_in_admin?
      false
    end

    # Only an imported order takes it, so no checkout ever offers it.
    def available_for_order?(order)
      order.is_a?(Spree::Order) && order.imported?
    end

    def actions
      %w[void]
    end

    # Nothing is ever charged through it, so shipping an order with an old
    # authorization neither waits for a charge nor tries one.
    def resolved_capture_method
      'manual'
    end

    # An old store's authorization has long expired, so there is nothing to
    # draw on. Capturing it would mark the order paid with no money behind it.
    def can_capture?(_payment)
      false
    end

    def can_void?(payment)
      payment.status != 'void'
    end

    # A captured payment is kept when an imported order is canceled. Money
    # handed back is recorded as a refund instead, as for any captured charge.
    def cancel_voids?(payment)
      !payment.completed?
    end

    def cancel(_response_code, payment = nil, refund: true)
      record_refund(payment) if refund && payment&.completed? && payment.credit_allowed.positive?
      recorded
    end

    def authorize(*)
      recorded
    end

    def purchase(*)
      recorded
    end

    def capture(*)
      recorded
    end

    def void(*)
      recorded
    end

    def credit(*, **)
      recorded
    end

    private

    def record_refund(payment)
      result = Spree.refund_create_workflow.call(payment: payment, amount: payment.credit_allowed)
      raise Spree::Core::GatewayError, result.error.to_s if result.failure?
    end

    def recorded
      Spree::PaymentResponse.new(true, '', {}, {})
    end
  end
end
