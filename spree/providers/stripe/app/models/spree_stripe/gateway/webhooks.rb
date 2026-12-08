module SpreeStripe
  class Gateway < ::Spree::Gateway
    # Webhook signature verification and endpoint registration.
    #
    # Signing secrets live in the gateway's own preferences. Before 6.0 they were
    # rows in spree_stripe_webhook_keys joined to payment methods many-to-many;
    # with a payment method now owned by exactly one store there is a single
    # endpoint per gateway, so a preference carries the same data. Existing
    # secrets are carried over by `spree:upgrade:migrate_stripe_webhook_keys`.
    module Webhooks
      extend ActiveSupport::Concern

      # Only events with a handler — subscribing to more would silently drop
      # deliveries and bake phantom events into the endpoint's identity.
      # setup_intent.succeeded is deliberately absent: healing an abandoned
      # setup session by webhook needs core's webhook contract to learn about
      # setup sessions first (it only routes payment sessions today).
      SUPPORTED_EVENTS = %w[
        payment_intent.amount_capturable_updated
        payment_intent.payment_failed
        payment_intent.succeeded
      ].freeze

      WEBHOOK_EVENT_ACTIONS = {
        'payment_intent.succeeded' => :captured,
        'payment_intent.amount_capturable_updated' => :authorized,
        'payment_intent.payment_failed' => :failed
      }.freeze

      included do
        # Both written by CreateGatewayWebhooks once Stripe has registered the
        # endpoint — Stripe issues the secret and only reveals it at creation.
        # An operator has nothing to type here, and a value typed over one
        # would break the signature check it exists to satisfy.
        preference :webhook_signing_secret, :password, internal: true
        preference :webhook_endpoint_id, :string, internal: true

        after_commit :create_webhook_endpoint_async, on: %i[create update]
      end

      # Translates a Stripe event into the normalized shape core's webhook
      # controller and `Spree::Payments::HandleWebhook` consume. Everything
      # after this — idempotency, locking, payment creation, order completion —
      # belongs to core.
      #
      # @param raw_body [String]
      # @param headers [Hash]
      # @return [Hash, nil] nil for events this gateway does not act on
      # @raise [Spree::PaymentMethod::WebhookSignatureError]
      def parse_webhook_event(raw_body, headers)
        event = verify_webhook_signature(raw_body, headers)

        action = WEBHOOK_EVENT_ACTIONS[event.type]
        return nil unless action

        payment_session = Spree::PaymentSessions::Stripe.find_by(
          payment_method: self,
          external_id: event.data.object[:id]
        )
        return nil unless payment_session
        # A payment that is not the session's amount and currency settles
        # nothing, and is reported for staff to check at Stripe.
        if action != :failed && (problem = settlement_problem(payment_session, event.data.object))
          Rails.error.report(
            Spree::Core::GatewayError.new(problem),
            handled: true, context: { payment_session_id: payment_session.id }, source: 'spree_stripe'
          )
          return nil
        end

        # The charge the failure is for, so a late decline of an earlier
        # attempt is not taken for the failure of the payment that settled.
        metadata = action == :failed ? { 'stripe_charge_id' => event.data.object[:latest_charge] }.compact : {}

        { action: action, payment_session: payment_session, metadata: metadata }
      end

      def create_webhook_endpoint
        SpreeStripe::CreateGatewayWebhooks.new.call(payment_method: self)
      end

      private

      def verify_webhook_signature(raw_body, headers)
        signature = headers['HTTP_STRIPE_SIGNATURE']

        webhook_signing_secrets.each do |secret|
          return Stripe::Webhook.construct_event(raw_body, signature, secret)
        rescue Stripe::SignatureVerificationError
          next
        rescue JSON::ParserError
          # construct_event parses before it verifies, so a malformed body
          # never reaches the signature check. Unauthenticated garbage is a
          # rejected webhook, not a server error to retry.
          raise Spree::PaymentMethod::WebhookSignatureError, 'Malformed webhook payload'
        end

        raise Spree::PaymentMethod::WebhookSignatureError, 'Invalid webhook signature'
      end

      # Development only: the Stripe CLI signs forwarded events with its own
      # secret rather than the endpoint's. Accepting it anywhere else would
      # make one leaked value a forgery key for every gateway in the install.
      def webhook_signing_secrets
        secrets = [preferred_webhook_signing_secret]
        secrets << ENV['STRIPE_SIGNING_SECRET'] if Rails.env.development?
        secrets.select(&:present?)
      end

      # A stored secret means the endpoint is already registered — unless the
      # key now points at a different Stripe account.
      def create_webhook_endpoint_async
        return if only_webhook_registration_changed?
        return if preferred_webhook_signing_secret.present? && !stripe_secret_key_changed?

        SpreeStripe::CreateWebhookEndpointJob.perform_later(id, connect: false)
      end
    end
  end
end
