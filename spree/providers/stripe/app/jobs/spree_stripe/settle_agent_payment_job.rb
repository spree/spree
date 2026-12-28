module SpreeStripe
  # Asks Stripe what became of an agent's charge whose answer was lost, for an
  # agent that never asks itself. A charge Stripe did not take frees the cart.
  # One it took is recorded here, and its webhook places the order.
  class SettleAgentPaymentJob < BaseJob
    # Stripe could not say what happened.
    class OutcomeUnknown < StandardError; end

    retry_on StandardError, wait: :polynomially_longer, attempts: 10
    discard_on ActiveJob::DeserializationError

    # Enqueued inside the cart's lock, before the session is committed.
    self.enqueue_after_transaction_commit = true

    # @param payment_session_id [Integer]
    def perform(payment_session_id)
      payment_session = Spree::PaymentSession.find_by(id: payment_session_id)
      return unless payment_session&.processing?

      Spree::Current.store = payment_session.store
      result = Spree.payment_session_complete_workflow.call(payment_session: payment_session)
      raise OutcomeUnknown, "Payment session #{payment_session_id}: #{result.error}" if result.failure?
    end
  end
end
