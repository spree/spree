module Spree
  module PaymentSessions
    # Completes a payment session when the customer returns from the gateway —
    # the synchronous twin of Spree::Payments::HandleWebhook, which settles the
    # same session when the gateway reports out of band. Either can arrive
    # first; both settle through PaymentSession#settle_payment!.
    #
    # In the workflow tier because completion is network I/O (the gateway
    # verifies the session before settling), and because this is the one
    # moment a host can veto settlement on the synchronous path — the webhook
    # path deliberately has no veto, since money that already moved cannot be
    # rejected.
    class Complete < Spree::Workflow
      hooks :validate, :after_complete

      # @param payment_session [Spree::PaymentSession]
      # @param params [Hash] gateway-specific completion params from the client
      def perform(payment_session:, params: {})
        super

        # A replayed confirm on a settled session is idempotent, not an error,
        # unless its payment still has to go back after a return that failed.
        if payment_session.completed?
          external_step :return_unapplied_payment if payment_session.own_payment&.unapplied?
          halt!(payment_session)
        end

        run_hooks :validate

        external_step :complete_at_gateway
        external_step :return_unapplied_payment if payment_session.own_payment&.unapplied?

        run_hooks :after_complete
        success(payment_session.reload)
      end

      private

      # Money Spree does not keep goes back at once, while the buyer is here
      # to pay again, rather than when the gateway's webhook arrives.
      # A payment staff have to refund by hand is not on its way back yet, so
      # the buyer is asked to get in touch before paying again.
      def return_unapplied_payment
        returned = Spree.payment_session_return_payment_workflow.call(payment_session: payment_session)
        on_its_way = returned.success? && !payment_session.own_payment&.metadata.to_h.key?(Spree::Payment::REFUND_BY_HAND)
        code = on_its_way ? 'payment_returned' : 'payment_return_pending'
        failure(payment_session, code: code, message: I18n.t("spree.#{code}"))
      end

      def complete_at_gateway
        payment_session.payment_method.complete_payment_session(
          payment_session: payment_session,
          params: params
        )
      rescue Spree::Core::GatewayError => error
        failure(payment_session, error.message)
      end
    end
  end
end
