require 'spec_helper'

RSpec.describe Spree::Api::AgentDiscovery do
  subject(:problem) { described_class.new(store).check.problem }

  let(:store) { Spree::Store.new(preferred_storefront_url: 'https://shop.example.com') }
  let(:endpoint) { 'https://shop.example.com/mcp' }
  let(:profile_body) { { ucp: { services: { 'dev.ucp.shopping' => [{ transport: 'mcp', endpoint: endpoint }] } } }.to_json }
  let(:profile) { answer(200, profile_body) }
  let(:mcp) { answer(405) }

  def answer(status = nil, body = '', **attributes)
    Spree::GuardedFetch::Result.new(status: status, body: body, **attributes)
  end

  before do
    allow(Spree::GuardedFetch).to receive(:get) do |url, max_bytes:, allow_internal:|
      raise ArgumentError unless max_bytes && allow_internal

      { 'https://shop.example.com/.well-known/ucp' => profile, 'https://shop.example.com/mcp' => mcp }.fetch(url)
    end
  end

  it 'finds no problem when the profile names the storefront MCP address and it answers 405' do
    expect(problem).to be_nil
  end

  context 'when the storefront answers neither address' do
    let(:profile) { answer(404) }
    let(:mcp) { answer(404) }

    it { is_expected.to eq('agent_routes_missing') }
  end

  context 'when /mcp falls through to a localized page' do
    let(:profile) { answer(404) }
    let(:mcp) { answer(307, error: :redirect) }

    it { is_expected.to eq('agent_routes_missing') }
  end

  context 'when /mcp is mounted but there is no profile' do
    let(:profile) { answer(404) }

    it { is_expected.to eq('storefront_key_not_server_side') }

    context 'because nothing serves it' do
      let(:profile) { answer(404, '<html>Not found</html>') }

      it { is_expected.to eq('agent_routes_missing') }
    end
  end

  context 'when the profile names another address' do
    let(:endpoint) { 'https://other.example.com/mcp' }

    it { is_expected.to eq('agent_address_mismatch') }
  end

  ['<html></html>', '[]', '"ucp"', '{"ucp":"x"}', '{"ucp":{"services":{"dev.ucp.shopping":["x"]}}}', "\xFF"].each do |body|
    context "when the profile is #{body.inspect}" do
      let(:profile_body) { body }

      it { is_expected.to eq('agent_routes_missing') }
    end
  end

  context 'when a page too large to be a profile answers' do
    let(:profile) { answer(200, nil, error: :too_large) }

    it { is_expected.to eq('agent_routes_missing') }
  end

  context 'when the storefront URL redirects' do
    let(:profile) { answer(308, error: :redirect, location: 'https://www.shop.example.com/.well-known/ucp') }

    it { is_expected.to eq('storefront_redirects') }
  end

  ['https://login.example.com/sso?next=/.well-known/ucp', '/password', 'file:///.well-known/ucp', 'https://[bad', nil].each do |location|
    context "when the profile redirects to #{location.inspect}" do
      let(:profile) { answer(302, error: :redirect, location: location) }

      it { is_expected.to eq('storefront_unreachable') }
    end
  end

  {
    'does not connect' => { error: :connection_failed },
    'is on a private address' => { error: :private_address },
    'times out mid-answer' => { status: 200, error: :timeout },
    'fails' => { status: 502 },
    'is rate limited' => { status: 429 },
    'asks for a password' => { status: 401 }
  }.each do |description, result|
    context "when the profile #{description}" do
      let(:profile) { Spree::GuardedFetch::Result.new(**result) }

      it { is_expected.to eq('storefront_unreachable') }
    end
  end

  context 'when only /mcp fails' do
    let(:mcp) { answer(503) }

    it { is_expected.to eq('storefront_unreachable') }
  end

  describe 'the kept answer' do
    around do |example|
      cache = Rails.cache
      Rails.cache = ActiveSupport::Cache::MemoryStore.new
      example.run
    ensure
      Rails.cache = cache
    end

    it 'asks the storefront again only on refresh or for a new address' do
      2.times { described_class.new(store).check }
      expect(Spree::GuardedFetch).to have_received(:get).twice

      described_class.new(store).check(refresh: true)
      expect(Spree::GuardedFetch).to have_received(:get).exactly(4).times

      store.preferred_storefront_url = 'https://new.example.com'
      allow(Spree::GuardedFetch).to receive(:get).and_return(answer(404))
      expect(described_class.new(store).check.problem).to eq('agent_routes_missing')
    end
  end
end
