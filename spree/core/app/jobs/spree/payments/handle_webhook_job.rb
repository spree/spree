module Spree
  module Payments
    class HandleWebhookJob < Spree::BaseJob
      queue_as Spree.queues.payment_webhooks

      retry_on ActiveRecord::Deadlocked, wait: 5.seconds, attempts: 3
      retry_on ActiveRecord::LockWaitTimeout, wait: 5.seconds, attempts: 3
      discard_on ActiveRecord::RecordNotFound

      # The gateway got its 200 when this job was enqueued and will not send
      # the webhook again, so a failed settlement (a gateway 5xx, a lock
      # timeout swallowed by the workflow) must be retried here or the
      # buyer is charged without an order. Safe to replay: the workflow
      # skips a payment that is already completed.
      class SettlementFailed < StandardError; end

      # Reported, not raised: a settled session whose cart cannot become an
      # order and has no payment recorded to return.
      class CompletionBlocked < StandardError; end

      # Returning the payment of a cart that cannot complete failed; retried,
      # then left to the job's own error reporting.
      class ReturnFailed < StandardError; end

      # The cart failed only on stock that may come back (see
      # Spree::Carts::CompletionFailure#awaiting_stock?). Retried until every
      # reservation that could be holding the stock has expired: the store's
      # reservation TTL (Spree::Store#preferred_stock_reservation_ttl_minutes,
      # unbounded) plus STOCK_GRACE after settlement. Past that, its payment
      # is returned like any other blocked completion.
      class StockUnavailable < StandardError; end

      STOCK_RETRY_WAIT = 5.minutes
      # Leaves the expiry job time to release reservations past their TTL.
      STOCK_GRACE = 10.minutes

      retry_on SettlementFailed, wait: :polynomially_longer, attempts: 5
      retry_on ReturnFailed, wait: :polynomially_longer, attempts: 5
      # The payment already failed; a replay only asks the provider to cancel again.
      retry_on Spree::Payments::HandleWebhook::CancelFailed, wait: :polynomially_longer, attempts: 5
      # Bounded by #stock_retry_deadline, not an attempt count: a store's
      # reservation TTL can outlast any fixed number of attempts.
      retry_on StockUnavailable, wait: STOCK_RETRY_WAIT, attempts: :unlimited

      # metadata defaults to {} so jobs enqueued before it was passed still run.
      def perform(payment_method_id:, action:, payment_session_id:, metadata: {})
        payment_method = Spree::PaymentMethod.find(payment_method_id)
        Spree::Current.store = payment_method.store
        payment_session = Spree::PaymentSession.find(payment_session_id)

        result = Spree.payments_handle_webhook_workflow.call(
          payment_method: payment_method,
          action: action.to_sym,
          payment_session: payment_session,
          metadata: metadata
        )
        return unless result&.failure?

        failure = Spree::Carts::CompletionFailure.new(result)
        if failure.awaiting_stock? && Time.current < stock_retry_deadline(payment_session)
          raise StockUnavailable,
                "Payment session #{payment_session.id} settled, but its cart is out of stock (#{result.error}); " \
                'the buyer was charged without an order'
        end
        return return_blocked_payment(payment_session, failure) if failure.deterministic?

        raise SettlementFailed, "Payment session #{payment_session.id}: #{result.error}"
      end

      private

      # Measured from when the payment was settled, which a replay of the
      # webhook does not move. The workflow settles the session through
      # update_all, so it is read again rather than trusted from memory,
      # where it still carries the time it was last pending.
      def stock_retry_deadline(payment_session)
        session = Spree::PaymentSession.find(payment_session.id)
        settled_at = session.own_payment&.created_at || session.updated_at
        settled_at + Spree::StockReservation.ttl_for(session.cart || session.order) + STOCK_GRACE
      end

      # No retry can place the order, so the money goes back and the buyer
      # can pay again (see Spree::PaymentSessions::ReturnPayment, which
      # reports it).
      def return_blocked_payment(payment_session, failure)
        return report_blocked_completion(payment_session, failure) if payment_session.own_payment.nil?

        returned = Spree.payment_session_return_payment_workflow.call(
          payment_session: payment_session,
          reason: "its cart cannot be completed (#{failure.code})"
        )
        # A completion that got there first placed the order with this payment.
        return if returned.success? || Spree::Carts::CompletionFailure.new(returned).code == 'payment_applied'

        raise ReturnFailed,
              "Payment session #{payment_session.id} settled, but its cart cannot be completed (#{failure.code}), " \
              "and returning the payment failed: #{returned.error}"
      end

      # Charged without an order and nothing recorded to return: reported as
      # an unhandled error so the error tracker alerts on it, with what staff
      # need to find the money (the payment session's gateway reference) and
      # why the cart could not complete.
      def report_blocked_completion(payment_session, failure)
        error = CompletionBlocked.new(
          "Payment session #{payment_session.id} settled, but its #{payment_session.cart_id ? 'cart' : 'order'} " \
          "cannot be completed (#{failure.code}); the buyer was charged without an order"
        )

        Rails.error.report(
          error,
          handled: false,
          severity: :error,
          context: {
            payment_session_id: payment_session.id,
            payment_session_external_id: payment_session.external_id,
            cart_id: payment_session.cart_id,
            order_id: payment_session.order_id,
            code: failure.code,
            errors: failure.details[:errors] || failure.details[:message]
          }.compact,
          source: 'spree.payments.webhook'
        )
      end
    end
  end
end
