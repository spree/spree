module SpreeAdyen
  # A held payment Adyen had only received when the order was placed is
  # captured once its AUTHORISATION webhook settles it, since the capture at
  # placement was refused for it. The payment carries the due capture until it
  # is asked for, so a retried webhook job still asks, and no other delivery
  # races the order.placed capture of a payment authorised at checkout.
  class CaptureAuthorisedHeldPayments
    # @param workflow [Spree::Payments::HandleWebhook]
    # @return [void]
    def call(workflow)
      payment_session = workflow.payment_session
      return unless payment_session.is_a?(Spree::PaymentSessions::Adyen)

      payment = payment_session.own_payment
      return unless payment&.metadata.to_h.key?(Spree::PaymentSessions::Adyen::CAPTURE_DUE)

      order = payment_session.order
      return unless order&.completed?

      CaptureHeldPaymentsSubscriber.new.capture(order)
      payment.reload.update_columns(metadata: payment.metadata.except(Spree::PaymentSessions::Adyen::CAPTURE_DUE))
    end
  end
end
