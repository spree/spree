module Spree
  module Payments
    # Processes a normalized gateway webhook.
    #
    # In the workflow tier because it is the gateway's asynchronous entry
    # point into checkout: a duplicate delivery must not create a second
    # payment or complete an order twice, and integrations need somewhere to
    # observe a settled session without monkey-patching the service.
    class HandleWebhook < Spree::Workflow
      hooks :after_handle

      # The provider could not be asked to cancel a session whose payment
      # failed; HandleWebhookJob retries it.
      class CancelFailed < StandardError; end

      # Not processing: that is a capture in flight, which records its own outcome.
      REFUSABLE_STATUSES = %w[checkout pending].freeze

      # The payment created or found for the session — nil for terminal
      # actions (failed, canceled, refused) and for replayed deliveries.
      attr_reader :payment

      # @param payment_method [Spree::PaymentMethod] the method that received the webhook
      # @param action [Symbol] normalized action (:captured, :authorized, :failed, :canceled, :refused)
      # @param payment_session [Spree::PaymentSession, nil] nil is a no-op —
      #   webhooks arrive for sessions this store does not own
      # @param metadata [Hash] gateway-specific payload (charge data, psp reference)
      def perform(payment_method:, action:, payment_session:, metadata: {})
        super

        halt!(nil) if payment_session.nil?

        case action
        when :captured, :authorized then step :settle_session
        when :failed then step :fail_session
        when :canceled then step :cancel_session
        when :refused then step :fail_refused_payment
        else failure(payment_session, "Unknown webhook action: #{action}")
        end

        run_hooks :after_handle
        success(payment_session)
      end

      private

      def order
        @order ||= payment_session.owner
      end

      # Locked because a gateway may deliver the same event more than once,
      # and the redelivery races the checkout request that created the
      # session.
      def settle_session
        # Provider round trips happen here, before the lock — settlement
        # inside it must be pure database work.
        payment_session.prepare_for_settlement!

        order.with_lock do
          # Idempotency keys off the payment, not the session: an authorized
          # session is already completed (manual capture, delayed-notification
          # banks), and the capture webhook that follows must still be able to
          # complete its payment. Not halt! — that is forbidden inside a
          # transaction (there is nothing committed to halt with).
          step :ensure_payment unless payment_settled?
          step :complete_session
        end

        # Completing the owner is checked on its own, not folded into the
        # payment guard: a payment can be completed (a synchronous
        # confirmation, an earlier delivery) while the order is not, and a
        # redelivery or job retry must still place the order or the buyer
        # stays charged without one.
        #
        # After the lock commits, not inside it: completion that fails must
        # not roll the settled payment back with it. The gateway has the
        # money either way; committed, the payment is the record of it on
        # the cart (and fences the cart, see Spree::Cart#payment_session_settled?),
        # and a retry or redelivery resumes at completion. Carts::Complete
        # takes its own lock and replays an order a concurrent delivery placed.
        #
        # Money Spree does not keep goes back instead, after the lock since
        # that is gateway I/O; a retry or redelivery returns nothing twice.
        if payment_session.own_payment&.unapplied?
          step :return_unapplied_payment
        else
          step :complete_owner unless order.reload.completed?
        end
      rescue Spree::Workflow::FailureSignal
        raise
      rescue StandardError => error
        Rails.error.report(
          error,
          context: { payment_session_id: payment_session.id, order_id: order.id },
          source: 'spree.payments.webhook'
        )
        failure(payment_session, error.message)
      end

      # A requested payment waits on its provider's answer to a capture or
      # void, so a redelivered authorization leaves it alone.
      def payment_settled?
        payment_session.reload.own_payment&.status.in?(Spree::Payment::SETTLED_OR_WAITING_STATUSES)
      end

      # :captured means the gateway reports the funds as moved, so the payment
      # completes with a capture event; :authorized pends it (auth-only,
      # payment_state=balance_due) until an explicit capture. The webhook's
      # action decides, not the method's capture timing.
      def ensure_payment
        @payment = payment_session.settle_payment!(captured: action == :captured, metadata: metadata)
      end

      def complete_session
        payment_session.complete if payment_session.can_complete?
      end

      def complete_owner
        completable = order.is_a?(Spree::Order) ? (order.cart || order) : order
        Spree.carts_complete_workflow.call(cart: completable)
      end

      def return_unapplied_payment
        # No reason given: a job retrying a blocked cart's failed return lands here too.
        result = Spree.payment_session_return_payment_workflow.call(payment_session: payment_session)
        failure(payment_session, result.error.to_s) if result.failure?
      end

      # A session that already recorded its payment, such as a bank debit
      # accepted at checkout, fails through that payment: the order may have
      # been placed on it.
      def fail_session
        if payment_session.own_payment
          fail_refused_payment
          retire_failed_payment if payment_session.own_payment&.failed?
        elsif payment_session.can_fail?
          payment_session.fail(failure_kind: metadata.to_h['failure_kind'], reason: metadata.to_h['reason'],
                               reason_code: metadata.to_h['reason_code'], reference: metadata.to_h['reference'])
        end
      end

      # A session still open would keep the buyer from paying again. The
      # provider is asked to cancel it too: paid again, its money would land
      # on a payment that has already failed, and go unrecorded. Run again on
      # a redelivery, so a cancel that could not reach the provider is retried.
      def retire_failed_payment
        payment_session.fail_with_payment
        payment_session.payment_method.cancel_payment_session(payment_session: payment_session)
      rescue Spree::Core::GatewayError => e
        raise CancelFailed, e.message if e.is_a?(Spree::Core::AmbiguousGatewayError)

        # A refusal: asking again cannot change it.
        Rails.error.report(e, handled: true, context: { payment_session_id: payment_session.id }, source: 'spree.payments.webhook')
      rescue StandardError => e
        # The provider could not be asked, so the job asks again.
        raise CancelFailed, e.message
      end

      # The provider refused a payment it reported before the money moved. The
      # session decides whether the refusal names its payment, since the
      # delivery may have been parsed before that payment was written. One
      # captured, or waiting on a capture or void, is left to the answers for those.
      # A refusal of another attempt at checkout is kept as a failed payment.
      def fail_refused_payment
        payment = payment_session.own_payment
        failed = payment.present? && payment.with_lock do
          # Under the lock, so an authorisation settling it meanwhile is seen.
          next false unless payment_session.refused_payment?(payment, metadata)
          next false unless payment.status.in?(REFUSABLE_STATUSES)

          payment.skip_source_requirement = true if payment.source.blank?
          payment.failure_kind = Spree::PaymentResponse.normalize_failure_kind(metadata.to_h['failure_kind']).to_s
          payment.failure!
          payment.add_gateway_processing_error(metadata.to_h['reason'], code: metadata.to_h['reason_code']) if metadata.to_h['reason'].present?
          true
        end
        return record_refused_attempt unless failed

        order.update_statuses! if order.is_a?(Spree::Order)
      end

      def record_refused_attempt
        reference = payment_session.refused_attempt_reference(metadata)
        return if reference.blank?

        payment_session.record_refused_attempt(reference, failure_kind: metadata.to_h['failure_kind'], reason: metadata.to_h['reason'],
                                                          reason_code: metadata.to_h['reason_code'])
      end

      def cancel_session
        payment_session.cancel if payment_session.can_cancel?
      end
    end
  end
end
