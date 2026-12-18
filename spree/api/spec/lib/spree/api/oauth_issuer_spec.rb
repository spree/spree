require 'spec_helper'

# RFC 9207: a client talking to several authorization servers needs every
# authorization response to say which one sent it. Without an issuer, Codex
# falls back to a redirect path it derives per server, which never matches
# the callback a store registered.
RSpec.describe 'OAuth issuer' do
  let(:config) { Doorkeeper.config }

  around do |example|
    issuer = config.issuer
    url_options = Rails.application.routes.default_url_options.dup

    example.run
  ensure
    Rails.application.routes.default_url_options = url_options
    config.instance_variable_set(:@issuer, issuer)
  end

  def unset_issuer
    config.remove_instance_variable(:@issuer) if config.instance_variable_defined?(:@issuer)
  end

  it 'is the application origin once the application has booted' do
    expect(config.issuer).to eq(Spree::Api::Oauth.application_origin)
    expect(config.issuer).to be_present
  end

  describe '.assign_default_issuer!' do
    before { unset_issuer }

    it 'defaults to the configured application origin' do
      Rails.application.routes.default_url_options = { host: 'shop.example.com', protocol: 'https' }

      Spree::Api::Oauth.assign_default_issuer!

      expect(config.issuer).to eq('https://shop.example.com')
    end

    # A client compares the issuer character for character, and none of them
    # spells out the scheme's own port.
    it 'leaves out the default port of the scheme' do
      Rails.application.routes.default_url_options = { host: 'shop.example.com', protocol: 'HTTPS:', port: 443 }

      Spree::Api::Oauth.assign_default_issuer!

      expect(config.issuer).to eq('https://shop.example.com')
    end

    # The scheme Rails' own URL helpers use when none is configured.
    it 'is plain http when no protocol is configured' do
      Rails.application.routes.default_url_options = { host: 'localhost', port: 3000 }

      Spree::Api::Oauth.assign_default_issuer!

      expect(config.issuer).to eq('http://localhost:3000')
    end

    it 'is https when no protocol is configured and SSL is enforced' do
      allow(ActionDispatch::Http::URL).to receive(:secure_protocol).and_return(true)
      Rails.application.routes.default_url_options = { host: 'shop.example.com' }

      Spree::Api::Oauth.assign_default_issuer!

      expect(config.issuer).to eq('https://shop.example.com')
    end

    it 'reads a port given both in the host and as an option once' do
      Rails.application.routes.default_url_options = { host: 'shop.example.com:8443', protocol: 'https', port: 8443 }

      Spree::Api::Oauth.assign_default_issuer!

      expect(config.issuer).to eq('https://shop.example.com:8443')
    end

    it 'keeps any other port' do
      Rails.application.routes.default_url_options = { host: 'localhost', protocol: 'http', port: 3000 }

      Spree::Api::Oauth.assign_default_issuer!

      expect(config.issuer).to eq('http://localhost:3000')
    end

    it "keeps a host application's own issuer" do
      config.instance_variable_set(:@issuer, 'https://auth.example.com')
      Rails.application.routes.default_url_options = { host: 'shop.example.com' }

      Spree::Api::Oauth.assign_default_issuer!

      expect(config.issuer).to eq('https://auth.example.com')
    end

    # A host serving several domains may want each request to name its own.
    it "keeps a host application's choice of no issuer" do
      config.instance_variable_set(:@issuer, nil)
      Rails.application.routes.default_url_options = { host: 'shop.example.com' }

      Spree::Api::Oauth.assign_default_issuer!

      expect(config.issuer).to be_nil
    end

    # Guessing one from a request would let whoever sends the Host header
    # choose the issuer.
    it 'stays unset when no host is configured' do
      Rails.application.routes.default_url_options = {}
      Spree::Api::Config[:oauth_resource_origins] = []

      Spree::Api::Oauth.assign_default_issuer!

      expect(config.issuer).to be_nil
    ensure
      Spree::Api::Config[:oauth_resource_origins] = ['http://www.example.com']
    end

    it 'is the first added origin when no host is configured' do
      Rails.application.routes.default_url_options = {}
      Spree::Api::Config[:oauth_resource_origins] = ['https://admin.shop.example']

      Spree::Api::Oauth.assign_default_issuer!

      expect(config.issuer).to eq('https://admin.shop.example')
    ensure
      Spree::Api::Config[:oauth_resource_origins] = ['http://www.example.com']
    end
  end
end
