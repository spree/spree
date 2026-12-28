module SpreeStripe
  # Asks Stripe what became of an agent's charge whose answer was lost, for an
  # agent that never asks itself. A charge Stripe did not take frees the cart.
  # One it took is recorded here, and its webhook places the order.
  class SettleAgentPaymentJob < BaseJob
    # Stripe has not said what happened, or the money still has to go back.
    class OutcomeUnknown < StandardError; end

    # The request that queued the job has not saved the session yet.
    class SessionNotSaved < StandardError; end

    # After the last attempt the cart stays held, since the money may have been
    # taken, so staff are told which payment to look up at Stripe.
    retry_on StandardError, wait: :polynomially_longer, attempts: 10 do |job, error|
      payment_session = Spree::PaymentSession.find_by(id: job.arguments.first)
      Rails.error.report(error, handled: false, severity: :error, source: 'spree_stripe',
                                context: { payment_session_id: payment_session&.id, cart_id: payment_session&.cart_id,
                                           payment_intent_id: payment_session&.external_id })
      raise error
    end
    # A session that never appears was undone with its request, which the
    # webhook recovers.
    retry_on(SessionNotSaved, wait: 1.minute, attempts: 5) { nil }
    discard_on ActiveJob::DeserializationError

    # @param payment_session_id [Integer]
    def perform(payment_session_id)
      payment_session = Spree::PaymentSession.find_by(id: payment_session_id)
      raise SessionNotSaved if payment_session.nil?
      return unless unfinished?(payment_session)

      Spree::Current.store = payment_session.store
      result = Spree.payment_session_complete_workflow.call(payment_session: payment_session)
      return unless unfinished?(payment_session.reload)

      raise OutcomeUnknown, "Payment session #{payment_session_id}: #{result.error || 'Stripe is still processing the payment'}"
    end

    private

    # A payment that could not be returned leaves its session completed.
    def unfinished?(payment_session)
      payment_session.processing? || (payment_session.completed? && payment_session.own_payment&.unapplied?)
    end
  end
end
