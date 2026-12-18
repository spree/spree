# frozen_string_literal: true

require 'spec_helper'

describe Spree::StorefrontWebhook, type: :model do
  subject(:storefront_webhook) { described_class.new(store) }

  let(:store) { @default_store }

  before do
    allow(Resolv).to receive(:getaddresses).and_return(['93.184.216.34'])
    store.update!(preferred_storefront_url: 'https://shop.example.com')
  end

  it 'subscribes only to events Spree declares' do
    declared = Spree::Events.catalog.webhook_events.map(&:name)
    expect(described_class::SUBSCRIPTIONS - declared).to be_empty
  end

  describe '#url' do
    it 'is the webhook path on the storefront URL' do
      expect(storefront_webhook.url).to eq('https://shop.example.com/api/webhooks/spree')
    end

    it 'is nil without a storefront URL, whatever the email links fall back to' do
      store.update!(preferred_storefront_url: nil)
      expect(store.storefront_url).to be_present
      expect(storefront_webhook.url).to be_nil
    end
  end

  describe '#status' do
    it 'is not_configured without a storefront URL' do
      store.update!(preferred_storefront_url: nil)
      expect(storefront_webhook.status).to eq('not_configured')
      expect(storefront_webhook.endpoint).to be_nil
    end

    it 'is not_connected when no endpoint delivers to the storefront' do
      create(:webhook_endpoint, store: store, url: 'https://hooks.example.com/orders')
      expect(storefront_webhook.status).to eq('not_connected')
    end

    it 'is connected when an endpoint delivers to the storefront URL' do
      endpoint = create(:webhook_endpoint, store: store, url: 'https://shop.example.com/api/webhooks/spree')
      expect(storefront_webhook.status).to eq('connected')
      expect(storefront_webhook.endpoint).to eq(endpoint)
    end

    it 'is outdated when the newest storefront endpoint delivers to an old storefront URL' do
      create(:webhook_endpoint, store: store, name: 'Storefront', url: 'https://older.example.com/api/webhooks/spree', created_at: 2.days.ago)
      newest = create(:webhook_endpoint, store: store, name: 'Storefront', url: 'https://old.example.com/api/webhooks/spree')

      expect(storefront_webhook.status).to eq('outdated')
      expect(storefront_webhook.endpoint).to eq(newest)
    end

    it 'leaves an endpoint the merchant added for another storefront alone' do
      create(:webhook_endpoint, store: store, name: 'Staging', url: 'https://staging.example.com/api/webhooks/spree')
      expect(storefront_webhook.status).to eq('not_connected')
    end

    it 'ignores another store’s endpoints' do
      create(:webhook_endpoint, store: create(:store), url: 'https://shop.example.com/api/webhooks/spree')
      expect(storefront_webhook.status).to eq('not_connected')
    end
  end

  describe '#connect' do
    it 'creates an endpoint for the storefront that reveals its secret once' do
      expect(storefront_webhook.connect).to be(true)

      endpoint = storefront_webhook.endpoint
      expect(endpoint).to be_persisted
      expect(endpoint).to have_attributes(
        store: store,
        name: 'Storefront',
        url: 'https://shop.example.com/api/webhooks/spree',
        subscriptions: described_class::SUBSCRIPTIONS,
        active: true
      )
      expect(endpoint.secret_key_for_response).to be_present
      expect(storefront_webhook.status).to eq('connected')
    end

    it 'replaces an endpoint at an old storefront URL' do
      outdated = create(:webhook_endpoint, store: store, name: 'Storefront', url: 'https://old.example.com/api/webhooks/spree')

      expect(storefront_webhook.connect).to be(true)
      expect(storefront_webhook.endpoint.url).to eq('https://shop.example.com/api/webhooks/spree')
      expect(outdated.reload).to be_deleted
    end

    it 'keeps the events the replaced endpoint received' do
      create(
        :webhook_endpoint,
        store: store,
        name: 'Storefront',
        url: 'https://old.example.com/api/webhooks/spree',
        subscriptions: %w[order.placed product.updated]
      )

      expect(storefront_webhook.connect).to be(true)
      expect(storefront_webhook.endpoint.subscriptions).to match_array(described_class::SUBSCRIPTIONS | ['order.placed'])
    end

    it 'refuses without a storefront URL' do
      store.update!(preferred_storefront_url: nil)

      expect { expect(storefront_webhook.connect).to be(false) }.not_to change(Spree::WebhookEndpoint, :count)
      expect(storefront_webhook.errors.details[:base]).to include(error: :not_configured)
    end

    it 'refuses when already connected' do
      create(:webhook_endpoint, store: store, url: 'https://shop.example.com/api/webhooks/spree')

      expect { expect(storefront_webhook.connect).to be(false) }.not_to change(Spree::WebhookEndpoint, :count)
      expect(storefront_webhook.errors.details[:base]).to include(error: :already_connected)
    end

    it 'reports the endpoint’s validation errors and keeps the outdated endpoint' do
      outdated = create(:webhook_endpoint, store: store, name: 'Storefront', url: 'https://old.example.com/api/webhooks/spree')
      allow(Resolv).to receive(:getaddresses).with('shop.example.com').and_return(['10.0.0.5'])

      expect(storefront_webhook.connect).to be(false)
      expect(storefront_webhook.errors.details[:url]).to include(error: :internal_address_not_allowed)
      expect(outdated.reload).not_to be_deleted
    end
  end

  describe '#update_endpoint' do
    it 'moves the outdated endpoint to the storefront URL, keeps its secret and adds the missing events' do
      outdated = create(
        :webhook_endpoint,
        store: store,
        name: 'Storefront',
        url: 'https://old.example.com/api/webhooks/spree',
        subscriptions: ['order.placed']
      )
      secret = outdated.secret_key

      expect(storefront_webhook.update_endpoint).to be(true)
      expect(outdated.reload).to have_attributes(url: 'https://shop.example.com/api/webhooks/spree', secret_key: secret)
      expect(outdated.subscriptions).to match_array(described_class::SUBSCRIPTIONS | ['order.placed'])
      expect(storefront_webhook.status).to eq('connected')
      expect(storefront_webhook.endpoint.secret_key_for_response).to be_nil
    end

    it 'subscribes an incomplete endpoint to the events it misses' do
      endpoint = create(
        :webhook_endpoint,
        store: store,
        url: 'https://shop.example.com/api/webhooks/spree',
        subscriptions: %w[order.placed product.*]
      )

      expect(storefront_webhook.status).to eq('incomplete')
      expect(storefront_webhook.missing_subscriptions).not_to include('product.updated')
      expect(storefront_webhook.update_endpoint).to be(true)
      expect(endpoint.reload.subscriptions).to include('order.placed', 'collection.published', 'store.updated')
      expect(storefront_webhook.status).to eq('connected')
    end

    it 'refuses when there is nothing to update' do
      expect(storefront_webhook.update_endpoint).to be(false)
      expect(storefront_webhook.errors.details[:base]).to include(error: :nothing_to_update)
    end
  end
end
