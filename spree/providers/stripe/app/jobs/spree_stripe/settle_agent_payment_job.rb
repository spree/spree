module SpreeStripe
  # Asks Stripe what became of an agent's charge whose answer was lost, for an
  # agent that never asks itself. A charge Stripe did not take frees the cart.
  # One it took is recorded here, and its webhook places the order.
  class SettleAgentPaymentJob < BaseJob
    # Stripe could not say what happened.
    class OutcomeUnknown < StandardError; end

    # After the last attempt the cart stays held, since the money may have been
    # taken, so staff are told which payment to look up at Stripe.
    retry_on StandardError, wait: :polynomially_longer, attempts: 10 do |job, error|
      payment_session = Spree::PaymentSession.find_by(id: job.arguments.first)
      Rails.error.report(error, handled: false, severity: :error, source: 'spree_stripe',
                                context: { payment_session_id: payment_session&.id, cart_id: payment_session&.cart_id,
                                           payment_intent_id: payment_session&.external_id })
      raise error
    end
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
