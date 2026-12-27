module SpreeStripe
  module MaintenanceTasks
    # Subscribes each registered webhook endpoint to the refund events, which
    # settle a refund Stripe answered as pending. The endpoint and its signing
    # secret stay as they are.
    #
    # One refused key, such as a rotated one, is reported and does not stop the
    # other gateways.
    class AddRefundWebhookEvents < Spree::MaintenanceTask
      supports_dry_run

      def collection
        SpreeStripe::Gateway.order(:id)
      end

      def process(gateway)
        return tally(:not_registered) if gateway.preferred_webhook_endpoint_id.blank? || gateway.preferred_webhook_signing_secret.blank?
        return tally(:would_update) if dry_run?

        SpreeStripe::CreateGatewayWebhooks.new.add_missing_events(payment_method: gateway)
        tally(:updated)
      rescue Stripe::StripeError => e
        Rails.error.report(e, handled: true, context: { payment_method_id: gateway.id }, source: 'spree_stripe')
        tally(:failed)
      end
    end
  end
end
