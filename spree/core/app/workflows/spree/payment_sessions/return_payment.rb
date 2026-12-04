module Spree
  module PaymentSessions
    # Returns the money a session took that Spree does not keep: a payment
    # beyond what its cart or order still owed, or one whose cart cannot
    # become an order. The whole payment goes back, voided while only
    # authorised and refunded once captured, and stops counting towards its
    # owner; the session is canceled so the buyer can pay again.
    #
    # In the workflow tier because the void or refund is gateway I/O. Safe to
    # run again: money already asked back is not asked for twice.
    class ReturnPayment < Spree::Workflow
      hooks :after_return

      # Reported when the money is asked back, so staff can follow it up.
      class PaymentReturned < StandardError; end

      # The session's own payment — nil when nothing was recorded for it.
      attr_reader :payment

      # @param payment_session [Spree::PaymentSession]
      # @param reason [String, nil] why Spree does not keep it, for the report
      def perform(payment_session:, reason: nil)
        super

        @payment = payment_session.own_payment
        if payment
          step :mark_unapplied
          step :ensure_returnable
          external_step :return_money if money_held?
          step :stop_counting
        end
        step :retire_session

        run_hooks :after_return
        success(payment_session)
      end

      private

      # Recorded first, so a settlement report delivered again leaves it alone.
      def mark_unapplied
        payment.mark_unapplied!
      end

      # A capture still waiting on its provider has to finish before its
      # money can be refunded.
      def ensure_returnable
        failure(payment, I18n.t('spree.payment_requested_awaiting_provider')) if payment.requested_action == 'capture'
      end

      # Captured money not yet refunded, or an authorisation still standing.
      # A void already asked for is on its way.
      def money_held?
        return payment.credit_allowed.positive? if payment.completed?

        !payment.requested? && payment.can_void?
      end

      def money_held_now?
        payment.reload
        money_held?
      end

      def return_money
        result = if payment.completed?
                   Spree.refund_create_workflow.call(
                     payment: payment,
                     amount: payment.credit_allowed,
                     reason: Spree::RefundReason.payment_not_applied_reason(payment_session.store)
                   )
                 else
                   Spree.payment_void_workflow.call(payment: payment)
                 end
        if result.failure?
          # A concurrent return (the webhook job and the storefront) asked first; that one reports it.
          return unless money_held_now?

          failure(payment, result.error.to_s)
        end

        report_return
      end

      # A refunded payment stops counting at once, so a cart's buyer can pay
      # again and a placed order reads paid, without waiting for the provider
      # to confirm the refund. It stays listed with its refund. An authorised
      # one stops counting when its void is confirmed.
      def stop_counting
        return unless payment.completed? && payment.refunds.exists?

        payment.skip_source_requirement = true if payment.source.blank?
        payment.invalidate!
        owner = payment.owner
        owner.refresh_payment_total!
        owner.update_statuses! if owner.is_a?(Spree::Order) && owner.completed?
      end

      def retire_session
        payment_session.cancel_returned
      end

      def report_return
        error = PaymentReturned.new(
          "Payment session #{payment_session.id} took #{payment.amount.to_s('F')} #{payment_session.currency} " \
          "that Spree does not keep#{" (#{reason})" if reason.present?}, so it is being returned"
        )
        Rails.error.report(
          error,
          handled: true,
          severity: :warning,
          context: {
            payment_session_id: payment_session.id,
            payment_session_external_id: payment_session.external_id,
            payment_id: payment.id,
            cart_id: payment.cart_id,
            order_id: payment.order_id,
            reason: reason
          }.compact,
          source: 'spree.payments.return'
        )
      end
    end
  end
end
