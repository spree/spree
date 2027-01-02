module SpreeStripe
  # Registers a webhook endpoint with Stripe and stores the signing secret on
  # the payment method.
  #
  # A marketplace registers two: one for its own payment events, one for the
  # events originating inside its sellers' connected accounts. Stripe scopes
  # those separately and signs each with its own secret, so which endpoint is
  # being registered decides the URL, the events, and the preference the secret
  # lands in.
  class CreateGatewayWebhooks
    # @param payment_method [SpreeStripe::Gateway]
    # @param connect [Boolean] true registers the connected-accounts endpoint
    # @return [Stripe::WebhookEndpoint, nil]
    def call(payment_method:, events: nil, connect: false)
      events ||= connect ? SpreeStripe::Gateway::Connect::CONNECT_EVENTS : SpreeStripe::Gateway::Webhooks::SUPPORTED_EVENTS
      webhook_url = connect ? payment_method.connect_webhook_url : payment_method.webhook_url
      return if webhook_url.blank?

      api_options = { api_key: payment_method.preferred_secret_key }
      # Asked for in full rather than taking Stripe's default page of ten: an
      # account holds at most sixteen endpoints, so one call sees them all, and
      # a marketplace registers two per gateway. Missing our own is not a
      # harmless miss — Stripe does not treat the URL as unique, so the caller
      # would create a second endpoint beside it and every event would arrive
      # twice, half of them signed with a secret we do not hold.
      webhooks_data = Stripe::WebhookEndpoint.list({ limit: 100 }, api_options)[:data]

      # Kept even when it misses events added since it was registered: updating
      # it leaves its signing secret as it was.
      held = held_webhook(webhooks_data, webhook_url, payment_method, connect)
      return subscribe(held, events, api_options) if held.present?

      # Stripe only returns the signing secret when the endpoint is created, so a
      # pre-existing endpoint whose secret we do not hold has to be replaced. The
      # URL names this gateway, so nothing else can use it. Events an operator
      # added are carried over, unless they stopped them by disabling it.
      existing = webhooks_data.find { |webhook| webhook[:url] == webhook_url }
      if existing.present?
        events = all_events(existing, events) unless existing[:status] == 'disabled'
        Stripe::WebhookEndpoint.delete(existing[:id], {}, api_options)
      end

      create_webhook_endpoint(payment_method, webhook_url, events, connect, api_options)
    end

    # Subscribes the stored endpoint to the events it lacks. One at another
    # address than the store's is left as it is: that address may no longer
    # belong to the store, and Stripe would send it refund data.
    #
    # @param payment_method [SpreeStripe::Gateway]
    # @return [Stripe::WebhookEndpoint]
    # @raise [Stripe::StripeError] when Stripe refuses the key or no longer has the endpoint
    def add_missing_events(payment_method:)
      api_options = { api_key: payment_method.preferred_secret_key }
      webhook = Stripe::WebhookEndpoint.retrieve(payment_method.preferred_webhook_endpoint_id, api_options)
      return webhook if webhook[:url] != payment_method.webhook_url

      subscribe(webhook, SpreeStripe::Gateway::Webhooks::SUPPORTED_EVENTS, api_options)
    end

    private

    # The registered endpoint whose signing secret we hold.
    def held_webhook(webhooks_data, webhook_url, payment_method, connect)
      return if stored_secret(payment_method, connect).blank?

      webhooks_data.find do |webhook|
        webhook[:url] == webhook_url && webhook[:id] == stored_endpoint_id(payment_method, connect)
      end
    end

    # Adds the events the endpoint lacks and keeps any an operator added.
    def subscribe(webhook, events, api_options)
      wanted = all_events(webhook, events)
      return webhook if (wanted - webhook[:enabled_events].to_a).empty?

      Stripe::WebhookEndpoint.update(webhook[:id], { enabled_events: wanted }, api_options)
    end

    # Stripe takes '*', every event, only on its own.
    def all_events(webhook, events)
      enabled = webhook[:enabled_events].to_a
      enabled.include?('*') ? ['*'] : events | enabled
    end

    def stored_endpoint_id(payment_method, connect)
      connect ? payment_method.preferred_connect_webhook_endpoint_id : payment_method.preferred_webhook_endpoint_id
    end

    def stored_secret(payment_method, connect)
      if connect
        payment_method.preferred_connect_webhook_signing_secret
      else
        payment_method.preferred_webhook_signing_secret
      end
    end

    def create_webhook_endpoint(payment_method, webhook_url, events, connect, api_options)
      stripe_webhook = Stripe::WebhookEndpoint.create(
        { url: webhook_url, enabled_events: events, connect: connect },
        api_options
      )

      prefix = connect ? 'preferred_connect_webhook' : 'preferred_webhook'
      payment_method.update!(
        :"#{prefix}_endpoint_id" => stripe_webhook[:id],
        :"#{prefix}_signing_secret" => stripe_webhook[:secret]
      )

      stripe_webhook
    end
  end
end
