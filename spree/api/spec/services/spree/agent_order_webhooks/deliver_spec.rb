# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Spree::AgentOrderWebhooks::Deliver do
  use_record_fixtures

  subject(:deliver) { described_class.call(purchase: order, event_id: 'evt-1', occurred_at: 1_766_000_000) }

  let(:order) { spree_orders(:shipped) }
  let(:store) { order.store }
  let(:profile_url) { 'https://agent.example/profile' }
  let(:webhook_url) { 'https://agent.example/webhooks/orders' }
  let(:profile) do
    capability = { version: '2026-08-25', config: { webhook_url: webhook_url } }
    { ucp: { version: '2026-08-25', capabilities: { 'dev.ucp.shopping.order' => [capability] } } }
  end
  let(:checkout_id) { Spree::Cart.prefixed_id_for(order.cart_id) }
  let(:ucp_order) { { id: checkout_id, checkout_id: checkout_id, line_items: [] }.to_json }

  let(:fetched) { result(200, profile.to_json) }
  let(:built) { result(200, ucp_order) }
  let(:accepted) { result(202, '') }

  before do
    Spree::Order.where(id: order.id).update_all(cart_id: spree_carts(:filled).id, agent_profile_url: profile_url, agent_handed_off_at: Time.current)
    order.reload
    allow(store).to receive_messages(preferred_storefront_url: 'https://shop.example', signing_key: OpenSSL::PKey::EC.generate('prime256v1'))
    allow(Rails).to receive(:cache).and_return(ActiveSupport::Cache::MemoryStore.new)
    allow(Spree::GuardedFetch).to receive(:get).with(profile_url, anything).and_return(fetched)
    allow(Spree::GuardedFetch).to receive(:post).with('https://shop.example/mcp/orders', anything).and_return(built)
    allow(Spree::GuardedFetch).to receive(:post).with(webhook_url, anything).and_return(accepted)
  end

  def result(status, body = nil, error: nil)
    Spree::GuardedFetch::Result.new(status: status, body: body, error: error)
  end

  it 'asks the storefront for the UCP order and posts it to the agent', :aggregate_failures do
    deliver

    expect(Spree::GuardedFetch).to have_received(:post).with('https://shop.example/mcp/orders', anything) do |_url, options|
      sent = JSON.parse(options[:body])
      expect(sent).to include('id' => checkout_id, 'permalink_url' => 'https://shop.example')
      expect(sent['order']).to include('total' => '110.00')
      expect(options[:allow_internal]).to be(true)
    end
    expect(Spree::GuardedFetch).to have_received(:post).with(webhook_url, hash_including(body: ucp_order))
  end

  it "puts the agent's own id on the order and never sends the storefront its token", :aggregate_failures do
    Spree::Order.where(id: order.id).update_all(agent_handed_off_at: nil, token: 'secret-token')
    deliver

    expect(Spree::GuardedFetch).to have_received(:post).with('https://shop.example/mcp/orders', anything) do |_url, options|
      expect(JSON.parse(options[:body])).to include('id' => checkout_id)
      expect(options[:body]).not_to include('secret-token')
    end
    expect(Spree::GuardedFetch).to have_received(:post).with(webhook_url, anything) do |_url, options|
      agent_id = "#{checkout_id}.secret-token"
      expect(JSON.parse(options[:body])).to eq('id' => agent_id, 'checkout_id' => agent_id, 'line_items' => [])
    end
  end

  it "signs the post with the store's key and names the store's profile", :aggregate_failures do
    deliver

    expect(Spree::GuardedFetch).to have_received(:post).with(webhook_url, anything) do |_url, options|
      headers = options[:headers]
      expect(headers).to include(
        'Content-Type' => 'application/json',
        'UCP-Agent' => 'profile="https://shop.example/.well-known/ucp"',
        'Webhook-Id' => a_string_starting_with('evt-1-'), 'Idempotency-Key' => headers['Webhook-Id'], 'Webhook-Timestamp' => '1766000000',
        'Content-Digest' => Spree::HttpSignatures.content_digest(ucp_order)
      )
      expect(headers['Signature-Input']).to include(
        '("@method" "@authority" "@path" "ucp-agent" "idempotency-key" "content-digest" "content-type")', %(keyid="#{store.signing_jwk[:kid]}")
      )
      expect(headers['Signature']).to be_present
      # An agent's address never gets the allowances an admin's does.
      expect(options).not_to have_key(:allow_internal)
    end
  end

  it 'sends a purchase that has not changed only once' do
    2.times { described_class.call(purchase: order, event_id: 'evt-1', occurred_at: 1) }

    expect(Spree::GuardedFetch).to have_received(:post).with(webhook_url, anything).once
  end

  it 'sends an unchanged purchase to an agent that moved to another address' do
    moved_url = 'https://agent.example/moved'
    moved = result(200, profile.to_json.gsub(webhook_url, moved_url))
    allow(Spree::GuardedFetch).to receive(:get).with(profile_url, anything).and_return(fetched, moved)
    allow(Spree::GuardedFetch).to receive(:post).with(moved_url, anything).and_return(accepted)

    2.times { described_class.call(purchase: order, event_id: 'evt-1', occurred_at: 1) }

    expect(Spree::GuardedFetch).to have_received(:post).with(moved_url, anything).once
  end

  it 'posts nothing once its claim has run out' do
    allow(Spree::GuardedFetch).to receive(:post).with('https://shop.example/mcp/orders', anything) do
      travel described_class::CLAIM_TTL + 1.second
      built
    end

    expect { deliver }.to raise_error(described_class::Busy)
    expect(Spree::GuardedFetch).not_to have_received(:post).with(webhook_url, anything)
  end

  {
    'its claim ran out during a post that is answered' => [121, 202, described_class::Busy],
    'its claim ran out during a post left without an answer' => [121, nil, described_class::Failed],
    'the cache dropped its claim during a post left without an answer' => [0, nil, described_class::Failed]
  }.each do |description, (seconds, status, error)|
    it "sends the current order again when #{description}" do
      report = -> { described_class.call(purchase: order, event_id: 'evt-1', occurred_at: 1) }
      totals = []
      allow(Spree::GuardedFetch).to receive(:post).with('https://shop.example/mcp/orders', anything) do |_url, options|
        totals << JSON.parse(options[:body])['order']['total']
        built
      end
      stalled = true
      allow(Spree::GuardedFetch).to receive(:post).with(webhook_url, anything) do
        next accepted unless stalled

        stalled = false
        travel seconds.seconds
        Rails.cache.delete(['spree/agent_order_webhooks', store.id, order.prefixed_id, 'claim'])
        # Another worker sends a newer order before this post lands.
        Spree::Order.where(id: order.id).update_all(total: 5)
        report.call
        result(status, error: (:timeout if status.nil?))
      end

      expect(&report).to raise_error(error)
      report.call

      expect(totals).to eq(%w[110.00 5.00 5.00])
    end
  end

  { 'ran out' => 121, 'was dropped early by the cache' => 0 }.each do |description, seconds|
    it "leaves the claim of the delivery that took over when its own #{description}" do
      claim_key = ['spree/agent_order_webhooks', store.id, order.prefixed_id, 'claim']
      allow(Spree::GuardedFetch).to receive(:post).with('https://shop.example/mcp/orders', anything) do
        travel seconds.seconds
        Rails.cache.write(claim_key, 'another delivery', expires_in: 2.minutes)
        result(500)
      end

      expect { deliver }.to raise_error(described_class::Failed)
      expect(Rails.cache.read(claim_key)).to eq('another delivery')
    end
  end

  it 'sends it again after a failure' do
    allow(Spree::GuardedFetch).to receive(:post).with(webhook_url, anything).and_return(result(500), accepted)

    expect { described_class.call(purchase: order, event_id: 'evt-1', occurred_at: 1) }.to raise_error(described_class::Failed, /500/)
    described_class.call(purchase: order, event_id: 'evt-1', occurred_at: 1)

    expect(Spree::GuardedFetch).to have_received(:post).with(webhook_url, anything).twice
  end

  it 'keeps the id of a post that is tried again, unless the order changed meanwhile' do
    allow(Spree::GuardedFetch).to receive(:post).with(webhook_url, anything).and_return(result(500))
    report = -> { described_class.call(purchase: order, event_id: 'evt-1', occurred_at: 1) }

    2.times { expect(&report).to raise_error(described_class::Failed) }
    Spree::Order.where(id: order.id).update_all(total: 5)
    expect(&report).to raise_error(described_class::Failed)

    ids = []
    expect(Spree::GuardedFetch).to have_received(:post).with(webhook_url, anything).exactly(3).times do |_url, options|
      ids << options[:headers]['Webhook-Id']
    end
    expect(ids[0]).to eq(ids[1])
    expect(ids[2]).not_to eq(ids[0])
  end

  it 'sends one delivery of a purchase at a time, with the order as it stands when its turn comes', :aggregate_failures do
    second = -> { described_class.call(purchase: order, event_id: 'evt-2', occurred_at: 2) }
    allow(Spree::GuardedFetch).to receive(:post).with(webhook_url, anything) do
      expect(&second).to raise_error(described_class::Busy)
      accepted
    end
    deliver

    allow(Spree::GuardedFetch).to receive(:post).with(webhook_url, anything).and_return(accepted)
    # Written past the instance the job holds.
    Spree::Order.where(id: order.id).update_all(total: 5)
    second.call

    totals = []
    expect(Spree::GuardedFetch).to have_received(:post).with('https://shop.example/mcp/orders', anything).twice do |_url, options|
      totals << JSON.parse(options[:body])['order']['total']
    end
    expect(totals).to eq(%w[110.00 5.00])
  end

  it 'sends an order again when it returns to an earlier state after a post with no answer' do
    allow(Spree::GuardedFetch).to receive(:post).with(webhook_url, anything).and_return(accepted, result(nil, error: :timeout), accepted)
    report = -> { described_class.call(purchase: order, event_id: 'evt-1', occurred_at: 1) }

    report.call
    Spree::Order.where(id: order.id).update_all(total: 5)
    expect(&report).to raise_error(described_class::Failed)
    Spree::Order.where(id: order.id).update_all(total: 110)
    report.call

    expect(Spree::GuardedFetch).to have_received(:post).with(webhook_url, anything).exactly(3).times
  end

  it 'delivers nothing without a claim, even when the one it lost to has just ended' do
    allow(Rails.cache).to receive(:write).with(array_including('claim'), anything, anything).and_return(false)

    expect { deliver }.to raise_error(described_class::Busy)
    expect(Spree::GuardedFetch).not_to have_received(:post)
  end

  context 'when the profile lists several versions of the capability' do
    let(:profile) do
      older = { version: '2026-01-23', config: { webhook_url: 'https://agent.example/older' } }
      ours = { version: described_class::UCP_VERSION, config: { webhook_url: webhook_url } }
      { ucp: { capabilities: { 'dev.ucp.shopping.order' => [older, ours] } } }
    end

    it 'posts to the address of the version it sends' do
      deliver

      expect(Spree::GuardedFetch).to have_received(:post).with(webhook_url, anything)
    end
  end

  shared_examples 'a purchase the agent is not told about' do
    it 'posts nothing' do
      deliver

      expect(Spree::GuardedFetch).not_to have_received(:post)
    end
  end

  [
    ['has no order capability', { ucp: { capabilities: {} } }],
    ['gives no address', { ucp: { capabilities: { 'dev.ucp.shopping.order' => [{ version: '2026-08-25' }] } } }],
    ['is not shaped as one', { ucp: { capabilities: ['dev.ucp.shopping.order'] } }]
  ].each do |description, document|
    context "when the profile #{description}" do
      let(:profile) { document }

      it_behaves_like 'a purchase the agent is not told about'
    end
  end

  context 'when the store has no storefront URL' do
    before { allow(store).to receive(:preferred_storefront_url).and_return('') }

    it_behaves_like 'a purchase the agent is not told about'
  end

  ['http://agent.example/webhooks', 'not an address', 'https://', 42].each do |address|
    context "when the profile gives #{address.inspect} as the address" do
      let(:webhook_url) { address }

      it 'refuses it for good' do
        expect { deliver }.to raise_error(described_class::Refused)
        expect(Spree::GuardedFetch).not_to have_received(:post)
      end
    end
  end

  it 'refuses a private address for good, and tries a failed connection again' do
    allow(Spree::GuardedFetch).to receive(:get).and_return(result(nil, error: :private_address), result(nil, error: :timeout))

    expect { described_class.call(purchase: order, event_id: 'a', occurred_at: 1) }.to raise_error(described_class::Refused)
    expect { described_class.call(purchase: order, event_id: 'a', occurred_at: 1) }.to raise_error(described_class::Failed)
  end

  ['<html></html>', '[]', '{"id":"cart_other"}'].each do |body|
    context "when the storefront answers #{body}" do
      let(:built) { result(200, body) }

      it 'never signs it' do
        expect { deliver }.to raise_error(described_class::Failed)
        expect(Spree::GuardedFetch).not_to have_received(:post).with(webhook_url, anything)
      end
    end
  end
end
