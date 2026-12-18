require 'spec_helper'

# A resource identifier is trusted by its whole address. A client sent to
# another server that answers on the same path would otherwise be handed a
# token that this installation accepts.
RSpec.describe Spree::Api::Oauth do
  describe '.indicators_valid?' do
    it 'accepts a registered resource on the application origin' do
      expect(described_class.indicators_valid?(['http://www.example.com/api/v3/admin'])).to be(true)
    end

    it 'ignores letter case and the default port' do
      expect(described_class.indicators_valid?(['HTTP://WWW.Example.com:80/api/v3/admin'])).to be(true)
    end

    it 'refuses a path that differs, even by a trailing slash' do
      expect(described_class.indicators_valid?(['http://www.example.com/api/v3/admin/'])).to be(false)
    end

    it 'refuses a registered path on another origin' do
      expect(described_class.indicators_valid?(['https://attacker.example/api/v3/admin'])).to be(false)
    end

    it 'refuses a path with no origin' do
      expect(described_class.indicators_valid?(['/api/v3/admin'])).to be(false)
    end

    it 'reads an added host with no scheme as https' do
      Spree::Api::Config[:oauth_resource_origins] = ['http://www.example.com', 'admin.shop.example']

      expect(described_class.indicators_valid?(['https://admin.shop.example/api/v3/admin'])).to be(true)
    ensure
      Spree::Api::Config[:oauth_resource_origins] = ['http://www.example.com']
    end

    it 'refuses an address carrying a query or credentials' do
      expect(described_class.indicators_valid?(['http://www.example.com/api/v3/admin?x=1'])).to be(false)
      expect(described_class.indicators_valid?(['http://user@www.example.com/api/v3/admin'])).to be(false)
    end
  end

  describe '.resource_identifier' do
    it 'keeps an origin this installation answers on' do
      expect(described_class.resource_identifier(:admin, 'http://www.example.com')).to eq('http://www.example.com/api/v3/admin')
    end

    it 'replaces an origin it does not answer on with its own' do
      expect(described_class.resource_identifier(:admin, 'https://attacker.example')).
        to eq("#{described_class.trusted_origins.first}/api/v3/admin")
    end

    it 'names nothing when no origin is configured' do
      Spree::Api::Config[:oauth_resource_origins] = []
      allow(described_class).to receive(:application_origin).and_return('')

      expect(described_class.resource_identifier(:admin)).to be_nil
    ensure
      Spree::Api::Config[:oauth_resource_origins] = ['http://www.example.com']
    end
  end
end
