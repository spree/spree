require 'spec_helper'

# A resource identifier is trusted by its whole address. A client sent to
# another server that answers on the same path would otherwise be handed a
# token that this installation accepts.
RSpec.describe Spree::Api::Oauth do
  before { allow(described_class).to receive(:application_origin).and_return('https://shop.example.com') }

  describe '.indicators_valid?' do
    it 'accepts a registered resource at the application origin' do
      expect(described_class.indicators_valid?(['https://shop.example.com/api/v3/admin'])).to be(true)
    end

    it 'ignores letter case and the default port' do
      expect(described_class.indicators_valid?(['HTTPS://Shop.Example.com:443/api/v3/admin'])).to be(true)
    end

    it 'refuses a path that differs, even by a trailing slash' do
      expect(described_class.indicators_valid?(['https://shop.example.com/api/v3/admin/'])).to be(false)
    end

    it 'refuses a registered path on another origin' do
      expect(described_class.indicators_valid?(['https://attacker.example/api/v3/admin'])).to be(false)
    end

    it 'refuses the application host under another scheme or port' do
      expect(described_class.indicators_valid?(['http://shop.example.com/api/v3/admin'])).to be(false)
      expect(described_class.indicators_valid?(['https://shop.example.com:8443/api/v3/admin'])).to be(false)
    end

    it 'refuses a path with no origin' do
      expect(described_class.indicators_valid?(['/api/v3/admin'])).to be(false)
    end

    it 'refuses an address carrying a query or credentials' do
      expect(described_class.indicators_valid?(['https://shop.example.com/api/v3/admin?x=1'])).to be(false)
      expect(described_class.indicators_valid?(['https://user@shop.example.com/api/v3/admin'])).to be(false)
    end

    it 'refuses everything when no address is configured' do
      allow(described_class).to receive(:application_origin).and_return('')

      expect(described_class.indicators_valid?(['https://shop.example.com/api/v3/admin'])).to be(false)
    end
  end

  describe '.resource_identifier' do
    it 'names the resource at the application origin' do
      expect(described_class.resource_identifier(:admin)).to eq('https://shop.example.com/api/v3/admin')
    end

    it 'ignores the origin a request names' do
      expect(described_class.resource_identifier(:admin, 'https://attacker.example')).
        to eq('https://shop.example.com/api/v3/admin')
    end

    it 'names nothing when no origin is configured' do
      allow(described_class).to receive(:application_origin).and_return('')

      expect(described_class.resource_identifier(:admin)).to be_nil
    end
  end

  describe 'the store' do
    let(:store) { Spree::Store.new(preferred_storefront_url: 'https://www.example.com') }

    before do
      allow(Spree::Current).to receive(:store).and_return(store)
      allow(Spree::Store).to receive(:with_storefront_url) { |origin| store if origin == store.preferred_storefront_url }
    end

    it "has one address, the storefront's /mcp" do
      expect(described_class.resource_identifier(:store, 'https://shop.example.com')).to eq('https://www.example.com/mcp')
      expect(described_class.resource_matches?(:store, 'https://www.example.com/mcp')).to be(true)
      expect(described_class.resource_matches?(:store, 'HTTPS://WWW.example.com:443/mcp/')).to be(true)
    end

    it 'refuses any other address' do
      %w[
        https://shop.example.com/mcp https://shop.example.com/api/v3/store https://www.example.com/api/v3/store
        https://www.example.com https://www.example.com/MCP https://www.example.com/mcp/x https://www.example.com/mcp?x=1
        http://www.example.com/mcp https://attacker.example/mcp urn:example:mcp
      ].each { |address| expect(described_class.resource_matches?(:store, address)).to be(false), address }
    end

    it 'is not the Admin API' do
      expect(described_class.resource_matches?(:admin, 'https://www.example.com/mcp')).to be(false)
      expect(described_class.resource_matches?(:store, 'https://shop.example.com/api/v3/admin')).to be(false)
    end

    it 'has no address without a storefront URL' do
      store.preferred_storefront_url = nil

      expect(described_class.resource_identifier(:store)).to be_nil
      expect(described_class.resource_matches?(:store, '/mcp')).to be(false)
    end
  end

  describe 'origins the host app adds' do
    around do |example|
      original = Spree::Api::Config[:oauth_additional_origins]
      example.run
    ensure
      Spree::Api::Config[:oauth_additional_origins] = original
    end

    before { Spree::Api::Config[:oauth_additional_origins] = ['https://Admin.Example.com', 'tunnel.example.com', 'https://proxy.example/base'] }

    it 'lists them after the configured origin, normalized' do
      expect(described_class.application_origins).to eq(['https://shop.example.com', 'https://admin.example.com'])
    end

    it 'accepts the resource on one of them' do
      expect(described_class.indicators_valid?(['https://admin.example.com/api/v3/admin'])).to be(true)
    end

    it 'leaves off, and reports, an entry that is not an origin' do
      expect(described_class.invalid_additional_origins).to eq(['tunnel.example.com', 'https://proxy.example/base'])
      expect(described_class.indicators_valid?(['https://proxy.example/api/v3/admin'])).to be(false)
    end

    it 'names the resource on the origin a request names when it is listed' do
      expect(described_class.resource_identifier(:admin, 'https://admin.example.com')).
        to eq('https://admin.example.com/api/v3/admin')
    end

    it 'still refuses a foreign origin' do
      expect(described_class.indicators_valid?(['https://attacker.example/api/v3/admin'])).to be(false)
      expect(described_class.resource_identifier(:admin, 'https://attacker.example')).
        to eq('https://shop.example.com/api/v3/admin')
    end
  end

  describe '.resource_identifiers' do
    it 'still lists every resource at the application origin, with a deprecation warning' do
      expect(Spree::Deprecation).to receive(:warn).with(/removed in Spree 6\.4/)

      expect(described_class.resource_identifiers('https://attacker.example')).
        to include('https://shop.example.com/api/v3/admin')
    end
  end
end
