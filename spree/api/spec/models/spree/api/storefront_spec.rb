require 'spec_helper'

RSpec.describe Spree::Api::Storefront do
  use_record_fixtures :catalog

  let(:store) { spree_stores(:other) }
  let(:storefront) { described_class.new(store) }
  let(:url) { 'https://shop.example.com/api/webhooks/spree' }

  before do
    store.preferred_storefront_url = 'https://shop.example.com'
    allow_any_instance_of(Spree::WebhookEndpoint).to receive(:url_must_not_resolve_to_private_ip)
    allow_any_instance_of(Spree::WebhookDelivery).to receive(:queue_for_delivery!)
  end

  def endpoint(**attributes)
    store.webhook_endpoints.create!(name: 'Storefront', url: url, subscriptions: described_class::EVENTS, **attributes)
  end

  def create_delivery(endpoint, **attributes)
    Spree::WebhookDelivery.create!(
      webhook_endpoint: endpoint, event_name: 'product.updated', payload: { event: 'product.updated' }, **attributes
    )
  end

  def fresh_status
    described_class.new(store).status
  end

  it 'names only events Spree publishes' do
    published = Spree::Events.catalog.webhook_events.map(&:name)

    expect(described_class::EVENTS - published).to be_empty
  end

  it 'is not connected without a storefront URL' do
    store.preferred_storefront_url = nil

    expect([storefront.status, storefront.webhook_url, storefront.endpoint]).to eq(['not_connected', nil, nil])
  end

  it 'saves the address and allows it to call the Store API, once' do
    2.times { storefront.connect!('https://new.example.com', allow_new_origin: true) }

    expect(store.reload.preferred_storefront_url).to eq('https://new.example.com')
    expect(store.allowed_origins.where(origin: 'https://new.example.com').count).to eq(1)
  end

  it 'creates the endpoint, and shows its key only then' do
    expect(storefront.status).to eq('sync_off')

    storefront.turn_on_sync!

    expect(storefront.endpoint.slice(:name, :url, :subscriptions).values).to eq(['Storefront', url, described_class::EVENTS])
    expect(storefront.secret_key).to eq(storefront.endpoint.secret_key)
    expect(described_class.new(store).secret_key).to be_nil
  end

  it 'moves the endpoint left at an old storefront URL, which keeps its key' do
    old = endpoint(url: 'https://old.example.com/api/webhooks/spree')
    key = old.secret_key
    expect(storefront.status).to eq('needs_update')

    storefront.turn_on_sync!

    expect(old.reload.slice(:url, :secret_key).values).to eq([url, key])
    expect(store.webhook_endpoints.count).to eq(1)
  end

  it 'leaves an endpoint added for another storefront alone' do
    endpoint(name: 'Staging', url: 'https://staging.example.com/api/webhooks/spree')

    expect(storefront.status).to eq('sync_off')
  end

  it 'adds the events an endpoint misses to the ones it has' do
    existing = endpoint(name: 'Mine', subscriptions: %w[order.placed product.*])
    expect(storefront.status).to eq('needs_update')

    storefront.turn_on_sync!

    expect(existing.reload.subscriptions).to include('order.placed', 'product.*', 'store.updated')
    expect(fresh_status).not_to eq('needs_update')
  end

  it 'keeps an endpoint that receives every event doing so' do
    existing = endpoint(subscriptions: [], active: false)

    storefront.turn_on_sync!

    expect(existing.reload.slice(:subscriptions, :active).values).to eq([[], true])
  end

  it 'resumes an endpoint Spree disabled' do
    endpoint.disable!(notify: false)
    expect(storefront.status).to eq('sync_paused')

    storefront.turn_on_sync!

    expect(storefront).to be_sync_on
  end

  it 'renews the key, keeping what is queued and trusting no answer to the old key' do
    existing = endpoint
    in_flight = create_delivery(existing, delivered_at: nil)
    create_delivery(existing, success: true, response_code: 200, delivered_at: 1.minute.ago)
    expect(storefront.status).to eq('working')
    key = existing.secret_key

    storefront.renew_key!

    expect(storefront.secret_key).to be_present
    expect(storefront.secret_key).not_to eq(key)
    in_flight.complete!(response_code: 200, execution_time: 10)
    expect(storefront.status).to eq('unknown')
    expect(existing.webhook_deliveries).to include(in_flight)
  end

  it 'never adds an address without the authority to, even one removed meanwhile' do
    allow(storefront).to receive(:allowed?).and_return(true)

    storefront.connect!('https://removed.example.com', allow_new_origin: false)

    expect(store.allowed_origins.where(origin: 'https://removed.example.com')).to be_empty
  end

  it 'trusts no answer from the old address after a move' do
    existing = endpoint
    create_delivery(existing, success: true, response_code: 200, delivered_at: Time.current)
    storefront.connect!('https://new.example.com', allow_new_origin: true)

    storefront.turn_on_sync!

    expect(storefront.endpoint).to eq(existing)
    expect(storefront.status).to eq('unknown')
  end

  describe "reading the storefront's answer" do
    let!(:existing) { endpoint }

    def answer(code, at: Time.current)
      create_delivery(existing, response_code: code, success: code == 200, delivered_at: at)
    end

    it 'is unknown before the first one' do
      expect(fresh_status).to eq('unknown')
    end

    { 200 => 'working', 503 => 'key_missing', 401 => 'key_mismatch', 404 => 'unsupported', 500 => 'unreachable',
      nil => 'unreachable' }.each do |code, status|
      it "is #{status} after #{code || 'no response'}" do
        answer(code)

        expect(fresh_status).to eq(status)
      end
    end

    it 'goes by the latest one' do
      answer(503, at: 2.hours.ago)
      answer(200, at: 1.hour.ago)

      expect(fresh_status).to eq('working')
    end

    it 'is checking while a test is out, and unknown once it stays unanswered' do
      answer(200, at: 1.hour.ago)
      storefront.check!
      expect(storefront.status).to eq('checking')

      travel(5.minutes) { expect(fresh_status).to eq('unknown') }
    end

    it 'goes by an answer newer than a test still out' do
      storefront.check!
      answer(200, at: 1.second.from_now)

      expect(fresh_status).to eq('working')
    end
  end
end
