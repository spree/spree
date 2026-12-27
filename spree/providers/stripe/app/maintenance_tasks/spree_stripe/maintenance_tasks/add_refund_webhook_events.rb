module SpreeStripe
  module MaintenanceTasks
    # Subscribes each registered webhook endpoint to the refund events, which
    # settle a refund Stripe answered as pending. The endpoint and its signing
    # secret stay as they are.
    #
    # One refused key, such as a rotated one, is logged and does not stop the
    # other gateways.
    class AddRefundWebhookEvents < Spree::MaintenanceTask
      supports_dry_run

      def collection
        SpreeStripe::Gateway.order(:id)
      end

      def process(gateway)
        return tally(:not_registered) if gateway.preferred_webhook_endpoint_id.blank? || gateway.preferred_webhook_signing_secret.blank?
        return tally(:would_update) if dry_run?

        gateway.create_webhook_endpoint
        tally(:updated)
      rescue Stripe::StripeError => e
        Rails.logger.warn("[spree_stripe] add_stripe_refund_webhook_events: gateway #{gateway.id} was refused: #{e.message}")
        tally(:failed)
      end
    end
  end
end
