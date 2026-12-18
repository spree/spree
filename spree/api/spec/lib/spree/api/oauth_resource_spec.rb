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

  describe '.resource_identifiers' do
    it 'still lists every resource at the application origin, with a deprecation warning' do
      expect(Spree::Deprecation).to receive(:warn).with(/removed in Spree 6\.4/)

      expect(described_class.resource_identifiers('https://attacker.example')).
        to include('https://shop.example.com/api/v3/admin')
    end
  end
end
