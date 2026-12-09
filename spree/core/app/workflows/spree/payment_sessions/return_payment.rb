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

        # Read afresh: a completion may have moved the session and its payment to an order.
        @payment = payment_session.reload.own_payment
        if payment
          step :mark_unapplied
          step :ensure_returnable
          if foreign_currency_capture?
            step :hand_to_staff
          elsif money_held?
            external_step :return_money
          end
          step :stop_counting
        end
        step :retire_session

        run_hooks :after_return
        success(payment_session)
      end

      private

      # Recorded first, so a settlement report delivered again leaves it alone.
      # A blocked cart's payment is claimed under the cart's lock, which
      # Spree::Carts::Complete holds while it moves the payment to the order it
      # places, so a cart placed meanwhile keeps its payment.
      def mark_unapplied
        return if payment.unapplied?

        failure(payment, code: 'payment_applied') unless claim_from_cart
      end

      def claim_from_cart
        cart = payment.cart
        return false if cart.nil?

        cart.with_lock do
          next false unless payment.reload.cart_id == cart.id

          payment.mark_unapplied!
          true
        end
      end

      # A capture still waiting on its provider has to finish before its
      # money can be refunded.
      def ensure_returnable
        failure(payment, I18n.t('spree.payment_requested_awaiting_provider')) if payment.requested_action == 'capture'
      end

      # Captured in another currency than its owner's, which a refund would
      # read the payment's amount in. Left for staff to refund at the provider,
      # and stops counting at once like a refunded one.
      def foreign_currency_capture?
        return false unless payment.completed?

        # The amount recorded is the session's unless all three agree.
        taken_in = payment.metadata.to_h[Spree::Payment::PROVIDER_CURRENCY].presence || payment_session.currency
        [taken_in, payment_session.currency].any? { |currency| !currency.to_s.casecmp?(payment.currency.to_s) }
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
        return unless payment.completed? && (payment.refunds.exists? || foreign_currency_capture?)

        owner = payment.owner
        # Under the lock settlement holds while it reads what is owed, and in
        # one transaction with the refresh, so a failed refresh is repeated.
        owner.with_lock do
          payment.skip_source_requirement = true if payment.source.blank?
          payment.invalidate!
          owner.refresh_payment_total!
          owner.update_statuses! if owner.is_a?(Spree::Order) && owner.completed?
        end
      end

      # Kept on the payment, where staff find it with the order, as well as
      # reported. Run again on a replay, which records it once.
      def hand_to_staff
        unless payment.metadata.to_h.key?(Spree::Payment::REFUND_BY_HAND)
          payment.add_gateway_processing_error(foreign_currency_message)
          payment.update_columns(metadata: payment.metadata.to_h.merge(Spree::Payment::REFUND_BY_HAND => true), updated_at: Time.current)
        end
        report_return
      end

      def return_message
        "Payment session #{payment_session.id} took #{payment.amount.to_s('F')} #{payment_session.currency} " \
          "that Spree does not keep#{" (#{reason})" if reason.present?}, so it is being returned"
      end

      # What the provider took is in its own currency, which Spree does not
      # record an amount in; the session's amount is only what was asked for.
      def foreign_currency_message
        taken_in = payment.metadata.to_h[Spree::Payment::PROVIDER_CURRENCY].presence || payment_session.currency
        "Payment session #{payment_session.id} was paid in #{taken_in.to_s.upcase}, not in #{payment.currency} " \
          "(the session was for #{payment_session.amount.to_d.to_s('F')} #{payment_session.currency}), " \
          'so check the amount at the payment provider and refund it there'
      end

      def retire_session
        payment_session.cancel_returned
      end

      def report_return
        error = PaymentReturned.new(foreign_currency_capture? ? foreign_currency_message : return_message)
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
