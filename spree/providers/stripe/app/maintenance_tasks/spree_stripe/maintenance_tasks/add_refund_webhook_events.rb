module SpreeStripe
  module MaintenanceTasks
    # Subscribes each registered webhook endpoint to the refund events, which
    # settle a refund Stripe answered as pending. The endpoint and its signing
    # secret stay as they are.
    #
    # Refunds still requested are then looked up at Stripe, as an outcome
    # reported before the endpoint had the events is never sent again.
    #
    # One refused key, such as a rotated one, is reported and does not stop the
    # other gateways.
    class AddRefundWebhookEvents < Spree::MaintenanceTask
      supports_dry_run

      def collection
        SpreeStripe::Gateway.order(:id)
      end

      def process(gateway)
        subscribe_endpoint(gateway)
        settle_requested_refunds(gateway)
      end

      private

      def subscribe_endpoint(gateway)
        return tally(:not_registered) if gateway.preferred_webhook_endpoint_id.blank? || gateway.preferred_webhook_signing_secret.blank?
        return tally(:would_subscribe) if dry_run?

        endpoint = SpreeStripe::CreateGatewayWebhooks.new.add_missing_events(payment_method: gateway)
        return tally(:endpoint_url_differs) if endpoint[:url] != gateway.webhook_url

        tally(:subscribed)
        # Left disabled: an operator may have meant it.
        tally(:endpoint_disabled) if endpoint[:status] == 'disabled'
      rescue Stripe::StripeError => e
        report_failure(e, :failed, payment_method_id: gateway.id)
      end

      def settle_requested_refunds(gateway)
        payments = Spree::Payment.where(payment_method_id: gateway.id)
        refunds = Spree::Refund.requested.where(payment_id: payments.select(:id)).where.not(transaction_id: nil)

        refunds.find_each do |refund|
          next tally(:would_check_refund) if dry_run?

          settle_refund(gateway, refund)
        end
      end

      def settle_refund(gateway, refund)
        outcome = gateway.refund_outcome(Stripe::Refund.retrieve(refund.transaction_id, gateway.api_options))
        return tally(:refund_still_pending) if outcome.nil?

        queued = Spree::Payments::HandleModificationWebhookJob.perform_later(
          payment_method_id: gateway.id,
          action: outcome[:action].to_s,
          reference: outcome[:reference],
          metadata: outcome[:metadata],
          received_at: Time.current.iso8601
        )
        tally(queued ? :refund_outcome_queued : :refund_failed_to_check)
      rescue Stripe::StripeError => e
        report_failure(e, :refund_failed_to_check, payment_method_id: gateway.id, refund_id: refund.id)
      end

      def report_failure(error, key, **context)
        Rails.error.report(error, handled: true, context: context, source: 'spree_stripe')
        tally(key)
      end
    end
  end
end
