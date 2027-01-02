require 'spec_helper'

RSpec.describe SpreeStripe::CreateGatewayWebhooks do
  subject { described_class.new.call(payment_method: payment_method) }

  let(:store) { @default_store }
  let(:payment_method) do
    SpreeStripe::Gateway.create!(
      name: 'Stripe 1',
      preferences: { publishable_key: ENV.fetch('STRIPE_PUBLISHABLE_KEY', 'pk_test_1234567890'),
                     secret_key: ENV.fetch('STRIPE_SECRET_KEY', 'sk_test_1234567890') },
      store: store
    )
  end
  let(:webhook_url) { 'https://spreecommerce.org/stripe/' }

  let(:stripe_webhooks) { Stripe::WebhookEndpoint.list({ limit: 100 }, payment_method.api_options)[:data] }
  let(:spree_webhook_endpoints) { stripe_webhooks.select { |webhook| webhook[:url] == webhook_url } }
  let(:stripe_webhook) { spree_webhook_endpoints.first }

  before { allow(payment_method).to receive(:webhook_url).and_return(webhook_url) }

  it 'creates a webhook endpoint and stores its credentials on the gateway', vcr: { cassette_name: 'create_gateway_webhooks' } do
    expect(Stripe::WebhookEndpoint).to receive(:create).
      with(hash_including(url: webhook_url, enabled_events: SpreeStripe::Gateway::Webhooks::SUPPORTED_EVENTS), anything).and_call_original

    subject

    expect(stripe_webhook.enabled_events).to match_array(SpreeStripe::Gateway::Webhooks::SUPPORTED_EVENTS)
    expect(stripe_webhook.status).to eq('enabled')

    expect(payment_method.reload.preferred_webhook_endpoint_id).to eq(stripe_webhook.id)
    expect(payment_method.preferred_webhook_signing_secret).to eq('<STRIPE_WEBHOOK_SIGNING_SECRET>')
  end

  context 'when the gateway has no webhook url' do
    before { allow(payment_method).to receive(:webhook_url).and_return(nil) }

    it 'does nothing' do
      expect(Stripe::WebhookEndpoint).not_to receive(:list)
      expect(subject).to be_nil
    end
  end

  context 'when a matching endpoint already exists' do
    context 'and the gateway already holds its id and signing secret' do
      before do
        payment_method.update!(
          preferred_webhook_endpoint_id: 'we_1TUq8w2ESifGlJezdHC8YApb',
          preferred_webhook_signing_secret: 'whsec_already_known'
        )
      end

      it 'reuses it without registering a new one', vcr: { cassette_name: 'existing_gateway_webhooks' } do
        expect(Stripe::WebhookEndpoint).not_to receive(:create)
        expect(Stripe::WebhookEndpoint).not_to receive(:delete)

        expect(subject[:id]).to eq('we_1TUq8w2ESifGlJezdHC8YApb')
        expect(payment_method.reload.preferred_webhook_signing_secret).to eq('whsec_already_known')
      end
    end

    context 'and it was registered before an event was added' do
      let(:endpoint) do
        Stripe::StripeObject.construct_from(id: 'we_held', url: webhook_url, enabled_events: %w[payment_intent.succeeded charge.succeeded])
      end

      before do
        payment_method.update!(preferred_webhook_endpoint_id: 'we_held', preferred_webhook_signing_secret: 'whsec_already_known')
        allow(Stripe::WebhookEndpoint).to receive(:list).and_return({ data: [endpoint] })
      end

      it 'adds the missing events and keeps the endpoint, its secret and its other events' do
        expect(Stripe::WebhookEndpoint).not_to receive(:create)
        expect(Stripe::WebhookEndpoint).not_to receive(:delete)
        expect(Stripe::WebhookEndpoint).to receive(:update).with(
          'we_held',
          { enabled_events: match_array(['charge.succeeded', *SpreeStripe::Gateway::Webhooks::SUPPORTED_EVENTS]) },
          { api_key: payment_method.preferred_secret_key }
        )

        subject
        expect(payment_method.reload.preferred_webhook_signing_secret).to eq('whsec_already_known')
      end

      it 'leaves an endpoint subscribed to every event as it is' do
        endpoint.enabled_events = ['*']
        expect(Stripe::WebhookEndpoint).not_to receive(:update)

        expect(subject).to eq(endpoint)
      end

      it 'replaces it when its signing secret is not held, keeping its other events' do
        payment_method.update!(preferred_webhook_endpoint_id: 'we_other_account')
        expect(Stripe::WebhookEndpoint).to receive(:create).
          with(hash_including(enabled_events: match_array(['charge.succeeded', *SpreeStripe::Gateway::Webhooks::SUPPORTED_EVENTS])), anything).
          and_return({ id: 'we_new', secret: 'whsec_new' })
        expect(Stripe::WebhookEndpoint).to receive(:delete).with('we_held', {}, payment_method.api_options)

        subject
        expect(payment_method.reload.preferred_webhook_endpoint_id).to eq('we_new')
      end

      it 'does not resume the other events of a disabled one it replaces' do
        payment_method.update!(preferred_webhook_endpoint_id: 'we_other_account')
        endpoint.status = 'disabled'
        allow(Stripe::WebhookEndpoint).to receive(:delete)
        expect(Stripe::WebhookEndpoint).to receive(:create).
          with(hash_including(enabled_events: SpreeStripe::Gateway::Webhooks::SUPPORTED_EVENTS), anything).
          and_return({ id: 'we_new', secret: 'whsec_new' })

        subject
      end
    end

    # Stripe only reveals the signing secret at creation time, so an endpoint we
    # cannot verify against has to be replaced.
    context 'and the gateway has no signing secret for it' do
      # The recorded endpoint is long gone from the Stripe account, so the
      # deletion is asserted rather than replayed.
      before { allow(Stripe::WebhookEndpoint).to receive(:delete) }

      it 'deletes the stale endpoint and registers a fresh one', vcr: { cassette_name: 'create_another_gateway_webhooks' } do
        expect(Stripe::WebhookEndpoint).to receive(:create).
          with(hash_including(url: webhook_url, enabled_events: SpreeStripe::Gateway::Webhooks::SUPPORTED_EVENTS), anything).and_call_original

        subject

        expect(Stripe::WebhookEndpoint).to have_received(:delete).
          with('we_1TUq8w2ESifGlJezdHC8YApb', {}, payment_method.api_options)

        expect(payment_method.reload.preferred_webhook_endpoint_id).to eq('we_1TUq8x2ESifGlJezmllQ9fRC')
        expect(payment_method.preferred_webhook_signing_secret).to eq('<STRIPE_WEBHOOK_SIGNING_SECRET>')
      end
    end
  end
end
