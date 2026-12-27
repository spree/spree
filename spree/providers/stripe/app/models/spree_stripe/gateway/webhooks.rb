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
        charge.refund.updated
        payment_intent.amount_capturable_updated
        payment_intent.payment_failed
        payment_intent.succeeded
        refund.failed
        refund.updated
      ].freeze

      WEBHOOK_EVENT_ACTIONS = {
        'payment_intent.succeeded' => :captured,
        'payment_intent.amount_capturable_updated' => :authorized,
        'payment_intent.payment_failed' => :failed
      }.freeze

      # charge.refund.updated covers accounts on a Stripe API version before
      # 2024-10-28, which send the other two only for refunds with no charge.
      REFUND_EVENTS = %w[charge.refund.updated refund.failed refund.updated].freeze
      # A refund in any other status is still waiting on Stripe.
      REFUND_STATUS_ACTIONS = {
        'succeeded' => :refund_succeeded,
        'failed' => :refund_failed,
        'canceled' => :refund_failed
      }.freeze

      # Marks the refunds this gateway creates with its id, to tell them from
      # refunds made in the Stripe dashboard or by another store on the account.
      REFUND_METADATA_KEY = 'spree_refund'.freeze
      REFUND_ID_METADATA_KEY = 'spree_refund_id'.freeze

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
      # @raise [Spree::PaymentMethod::WebhookSessionPendingError]
      def parse_webhook_event(raw_body, headers)
        event = verify_webhook_signature(raw_body, headers)
        return refund_outcome(event.data.object) if REFUND_EVENTS.include?(event.type)

        action = WEBHOOK_EVENT_ACTIONS[event.type]
        return nil unless action

        payment_session = Spree::PaymentSessions::Stripe.find_by(
          payment_method: self,
          external_id: event.data.object[:id]
        )
        if payment_session.nil?
          # An agent's payment is charged before its session is committed, so
          # its event can arrive first.
          raise Spree::PaymentMethod::WebhookSessionPendingError if agent_payment?(event.data.object)

          return nil
        end

        metadata = provider_metadata(event.data.object)
        return { action: action, payment_session: payment_session, metadata: metadata } unless action == :failed

        payment_intent = event.data.object
        # The refused charge, when Stripe names one, rather than the intent's latest.
        failure = { 'failure_kind' => intent_failure_kind(payment_intent).to_s,
                    'reason' => intent_failure_reason(payment_intent),
                    'reason_code' => intent_failure_code(payment_intent),
                    'reference' => intent_failure_reference(payment_intent) }.compact
        { action: action, payment_session: payment_session, metadata: metadata.merge(failure) }
      end

      def create_webhook_endpoint
        SpreeStripe::CreateGatewayWebhooks.new.call(payment_method: self)
      end

      # @param refund [Stripe::Refund]
      # @return [Hash, nil] nil while the refund is pending, when it is not
      #   Spree's, or when Spree already recorded that Stripe refused it
      def refund_outcome(refund)
        action = REFUND_STATUS_ACTIONS[refund.status]
        return if action.nil? || !own_refund?(action, refund)
        return if action == :refund_failed && already_refused?(refund)

        metadata = action == :refund_failed ? { 'reason' => refund.try(:failure_reason) }.compact : {}
        { action: action, reference: refund.id, metadata: metadata }
      end

      private

      # The mark is enough on its own, as the event can arrive before the refund
      # is saved. Refunds made before it existed are matched by their id.
      def own_refund?(action, refund)
        mark = refund.try(:metadata)&.[](REFUND_METADATA_KEY)
        return mark == prefixed_id if mark.present?

        modification_record(action, refund.id).present?
      end

      # A refund Stripe refused at once is saved without its Stripe id, so the
      # webhook repeating the refusal is matched by the id Spree gave it. One
      # that failed later has its Stripe id: a repeat repairs its order.
      def already_refused?(refund)
        refund_id = refund.try(:metadata)&.[](REFUND_ID_METADATA_KEY)
        return false if refund_id.blank?

        Spree::Refund.failed.where(transaction_id: nil, payment_id: Spree::Payment.where(payment_method_id: id).select(:id)).
          find_by_prefix_id(refund_id).present?
      end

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
