module SpreeAdyen
  # A held payment Adyen had only received when the order was placed is
  # captured once its AUTHORISATION webhook settles it, since the capture at
  # placement was refused for it.
  class CaptureAuthorisedHeldPayments
    # @param workflow [Spree::Payments::HandleWebhook]
    # @return [void]
    def call(workflow)
      payment_session = workflow.payment_session
      return unless payment_session.is_a?(Spree::PaymentSessions::Adyen)

      order = payment_session.order
      CaptureHeldPaymentsSubscriber.new.capture(order) if order&.completed?
    end
  end
end
