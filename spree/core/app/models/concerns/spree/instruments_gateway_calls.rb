# frozen_string_literal: true

module Spree
  # Marks a payment-gateway network call for tracing subscribers via the
  # 'gateway.spree_payments' notification. The payload is PII-safe by
  # design — gateway action and payment method class only; never amounts,
  # sources, credentials, or gateway responses.
  module InstrumentsGatewayCalls
    private

    # A record-only call never reaches the provider: it answers as a success
    # with no reference, so imported history is recorded without moving money.
    def instrument_gateway_call(action, payment_method, record_only: false, &)
      return Spree::PaymentResponse.new(true, '', {}, {}) if record_only

      ActiveSupport::Notifications.instrument(
        'gateway.spree_payments',
        action: action.to_s,
        payment_method_type: payment_method&.type,
        &
      )
    end

    # Keeps why the gateway refused on the payment, as a refusal it reports by
    # webhook is kept, so staff still see it after the request that met it.
    # An unknown outcome and an unreachable gateway are not refusals.
    #
    # @param response [Spree::PaymentResponse, nil] the answer the error came from
    def record_gateway_refusal(payment, error, response = nil)
      return unless gateway_refusal?(error, response)

      payment.add_gateway_processing_error(error.message, code: response.try(:reason_code))
    end

    # A refusal the gateway raised rather than answered leaves the payment
    # failed, as an answered one does. A session payment may have no source.
    def fail_refused_payment(payment, error)
      return unless payment.processing? && gateway_refusal?(error)

      payment.skip_source_requirement = true if payment.source.blank?
      payment.failure!
    end

    def gateway_refusal?(error, response = nil)
      return false if error.is_a?(Spree::Core::AmbiguousGatewayError) || error.is_a?(Spree::Core::GatewayConnectionError)
      return false if response&.outcome_unknown?

      error.message.present? || response.try(:reason_code).present?
    end
  end
end
