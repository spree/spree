require 'spec_helper'

# The two discovery documents are the whole of a consumer client's first
# impression: it reads them before it has any credential, and a missing or
# inconsistent field makes it stop rather than ask. Each required field gets
# its own assertion for that reason.
RSpec.describe 'OAuth discovery', type: :request do
  let(:store) { @default_store }

  # An OAuth resource is accepted only at the installation's own address, so
  # requests reach the test app there rather than at www.example.com.
  before { host! 'localhost:3000' }

  before { Spree::Api::Oauth.register_resource(:mcp, '/api/v3/admin/mcp') }

  describe 'GET /.well-known/oauth-authorization-server' do
    subject(:document) do
      get '/.well-known/oauth-authorization-server'
      JSON.parse(response.body)
    end

    it 'names every endpoint a client needs to run the code flow' do
      expect(document['authorization_endpoint']).to be_present
      expect(document['token_endpoint']).to be_present
    end

    # A client verifies PKCE support before it will proceed, so an absent or
    # `plain`-carrying list is enough for it to refuse the connection.
    it 'offers S256 and nothing weaker' do
      expect(document['code_challenge_methods_supported']).to eq(['S256'])
    end

    it 'advertises only the authorization-code family' do
      expect(document['grant_types_supported']).to include('authorization_code')
      expect(document['grant_types_supported']).not_to include('password', 'client_credentials')
    end

    it 'advertises audience-restricted tokens' do
      expect(document['resource_indicators_supported']).to be(true)
    end

    it 'offers Spree permission keys as scopes' do
      expect(document['scopes_supported']).to include('read_products', 'write_orders')
    end

    # RFC 9207. Codex keeps its registered loopback callback only for a
    # server that names itself in every authorization response; for any
    # other it adds a per-server path the store never registered.
    it 'names itself in authorization responses' do
      expect(document['issuer']).to eq(Spree::Api::Oauth.application_origin)
      expect(document['authorization_response_iss_parameter_supported']).to be(true)
    end

    # The issuer is what a client checks each response against, so whoever
    # sends the request must not be able to choose it.
    it 'does not take its issuer from the request host' do
      get '/.well-known/oauth-authorization-server', headers: { 'Host' => 'attacker.example' }

      expect(response.parsed_body['issuer']).to eq(Spree::Api::Oauth.application_origin)
    end
  end

  describe 'GET /api/v3/oauth/protected-resource/:resource_key' do
    it 'echoes the resource identifier a token must be bound to' do
      get '/api/v3/oauth/protected-resource/mcp'

      expect(response).to have_http_status(:ok)
      body = JSON.parse(response.body)
      # Built from the request rather than from anything configured, so a
      # deployment behind a proxy or reachable at several hostnames still
      # hands a client an identifier matching the URL it used.
      expect(body['resource']).to end_with('/api/v3/admin/mcp')
      expect(URI.parse(body['resource']).origin).to eq(URI.parse(response.request.base_url).origin)
      # The same issuer the authorization server metadata names, or a client
      # refuses the server it was sent to.
      expect(body['authorization_servers']).to eq([Spree::Api::Oauth.application_origin])
      expect(body['bearer_methods_supported']).to eq(['header'])
    end

    it 'is not found for a resource nothing registered' do
      get '/api/v3/oauth/protected-resource/nothing_here'

      expect(response).to have_http_status(:not_found)
    end
  end

  # The client id names the store, not the hostname. An installation serving
  # several stores from one API origin would otherwise send every consent to
  # whichever store that host resolves as, and a merchant would approve on
  # the wrong one.
  describe 'GET /oauth/authorize for another store\'s client' do
    it 'sends the browser to the store the client belongs to' do
      other = Spree::Store.create!(
        name: 'Other Store 1',
        url: 'other1.example.com',
        mail_from_address: 'no-reply@example.com',
        default_currency: 'USD',
        supported_currencies: 'USD,EUR,GBP',
        code: "other-#{SecureRandom.hex(4)}"
      )
      application = other.oauth_applications.create!(
        name: 'Other store client', redirect_uri: 'https://example.test/cb', confidential: false
      )

      get '/oauth/authorize', params: {
        client_id: application.uid, redirect_uri: 'https://example.test/cb', response_type: 'code'
      }

      expect(response).to have_http_status(:found)
      expect(response.location).to include(other.prefixed_id)
      expect(response.location).not_to include(store.prefixed_id)
    end

    # Resolving the hostname makes the default store current, and an app
    # that scopes queries by the current store would then miss the client.
    it 'finds the client before resolving the store from the hostname' do
      other = Spree::Store.create!(
        name: 'Other Store 2',
        url: 'other2.example.com',
        mail_from_address: 'no-reply@example.com',
        default_currency: 'USD',
        supported_currencies: 'USD,EUR,GBP',
        code: "other-#{SecureRandom.hex(4)}"
      )
      application = other.oauth_applications.create!(
        name: 'Other store client', redirect_uri: 'https://example.test/cb', confidential: false
      )
      expect(Spree.current_store_finder).not_to receive(:new)

      get '/oauth/authorize', params: {
        client_id: application.uid, redirect_uri: 'https://example.test/cb', response_type: 'code'
      }

      expect(response.location).to include(other.prefixed_id)
    end
  end

  # The endpoint exists so the metadata document can name it; it renders
  # nothing itself and hands the browser to the dashboard.
  describe 'GET /oauth/authorize' do
    it 'sends the browser to the dashboard with the request intact' do
      get '/oauth/authorize', params: {
        client_id: 'abc', redirect_uri: 'https://example.test/cb',
        response_type: 'code', scope: 'read_products', state: 'xyz'
      }

      expect(response).to have_http_status(:found)
      expect(response.location).to include('/oauth/authorize')
      expect(response.location).to include('state=xyz', 'client_id=abc')
    end
  end
end
