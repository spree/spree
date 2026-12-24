require 'spec_helper'

# Customer accounts are an OAuth resource of their own, known by one address:
# the storefront's /mcp. Neither it nor the Admin API accepts the other's
# grants.
RSpec.describe 'OAuth store resource', type: :request do
  use_record_fixtures

  let(:store) { @default_store }
  let(:admin) { spree_admin_users(:admin) }
  let(:customer) { spree_customers(:jane) }
  let(:resource) { 'https://shop.example/mcp' }
  let(:scope) { 'dev.ucp.shopping.order:read' }
  let(:verifier) { 'v' * 64 }
  let(:challenge) { Base64.urlsafe_encode64(Digest::SHA256.digest(verifier), padding: false) }
  let(:application) do
    store.oauth_applications.create!(name: 'Agent', redirect_uri: 'https://agent.example/cb', confidential: false)
  end

  before do
    host! 'localhost:3000'
    stub_store_preferences(storefront_url: 'https://shop.example')
  end

  def code_for(owner, resource:, scopes: scope)
    application.access_grants.create!(
      resource_owner: owner, redirect_uri: application.redirect_uri, expires_in: 600, scopes: scopes,
      resource: resource, code_challenge: challenge, code_challenge_method: 'S256'
    ).plaintext_token
  end

  def exchange(code, resource: nil)
    post '/oauth/token', params: { grant_type: 'authorization_code', code: code, client_id: application.uid,
                                   redirect_uri: application.redirect_uri, code_verifier: verifier, resource: resource }.compact
  end

  def consent(action = :get, **params)
    jwt = Spree::Api::V3::TestingSupport.generate_jwt(admin, audience: Spree::Api::V3::JwtAuthentication::JWT_AUDIENCE_ADMIN)
    public_send(action, '/api/v3/admin/oauth/authorize',
                params: { client_id: application.uid, redirect_uri: application.redirect_uri, response_type: 'code',
                          scope: 'read_products', code_challenge: challenge, code_challenge_method: 'S256' }.merge(params),
                headers: { 'Authorization' => "Bearer #{jwt}" })
  end

  describe 'the discovery document' do
    it 'names the storefront, this authorization server and the customer scopes only' do
      get '/api/v3/oauth/protected-resource/store'

      expect(response).to have_http_status(:ok)
      expect(response.parsed_body).to include(
        'resource' => resource,
        'authorization_servers' => [Spree::Api::Oauth.application_origin],
        'scopes_supported' => Spree::Api::Oauth::UCP_SCOPES
      )
    end

    it 'names the storefront whichever host is asked' do
      host! 'attacker.example'
      get '/api/v3/oauth/protected-resource/store'

      expect(response.parsed_body['resource']).to eq(resource)
    end

    it 'never names the host asked as the authorization server' do
      allow(Doorkeeper.config).to receive(:issuer).and_return(nil)
      host! 'attacker.example'

      get '/api/v3/oauth/protected-resource/store'
      expect(response.parsed_body['authorization_servers']).to eq([Spree::Api::Oauth.application_origin])

      allow(Spree::Api::Oauth).to receive(:application_origins).and_return([])
      get '/api/v3/oauth/protected-resource/store'
      expect(response).to have_http_status(:not_found)
    end

    it 'is not found while the store has no storefront URL, whatever origins it allows' do
      stub_store_preferences(storefront_url: nil)
      store.allowed_origins.create!(origin: 'https://other.example')

      get '/api/v3/oauth/protected-resource/store'

      expect(response).to have_http_status(:not_found)
    end
  end

  describe 'the token endpoint' do
    it 'accepts the address however it is written, and keeps one form of it' do
      exchange(code_for(customer, resource: resource), resource: 'HTTPS://Shop.Example:443/mcp/')
      expect(response).to have_http_status(:ok)
      expect(Spree::OauthAccessToken.last.resource).to eq(resource)

      post '/oauth/token', params: { grant_type: 'refresh_token', refresh_token: response.parsed_body['refresh_token'],
                                     client_id: application.uid, resource: "#{resource}/" }
      expect(response).to have_http_status(:ok)
      expect(Spree::OauthAccessToken.last.resource).to eq(resource)
    end

    it 'refuses an address with no path' do
      exchange(code_for(customer, resource: resource), resource: 'urn:example:mcp')

      expect(response).to have_http_status(:bad_request)
      expect(response.parsed_body['error']).to eq('invalid_target')
    end

    it 'refuses a grant for one resource when asked for the other' do
      exchange(code_for(customer, resource: resource), resource: Spree::Api::Oauth.resource_identifier(:admin))
      expect(response.parsed_body['error']).to eq('invalid_target')

      exchange(code_for(admin, resource: Spree::Api::Oauth.resource_identifier(:admin), scopes: 'read_products'), resource: resource)
      expect(response.parsed_body['error']).to eq('invalid_target')
    end
  end

  it 'opens nothing in the Admin API, even for a staff member' do
    token = application.access_tokens.create!(resource_owner: admin, scopes: 'read_products', expires_in: 3600, resource: resource)

    get '/api/v3/admin/products', headers: { 'Authorization' => "Bearer #{token.plaintext_token}" }

    expect(response).to have_http_status(:unauthorized)
  end

  describe 'the authorization endpoint' do
    def authorize(resource:)
      get '/oauth/authorize', params: { client_id: application.uid, redirect_uri: application.redirect_uri,
                                        response_type: 'code', state: 'xyz', resource: resource }

      Rack::Utils.parse_query(URI.parse(response.location).query)
    end

    it 'answers a registered client at once, however it sends the address' do
      [resource, "#{resource}/", [resource]].each do |requested|
        expect(authorize(resource: requested)).to include('error' => 'invalid_target', 'state' => 'xyz')
        expect(response.location).to start_with(application.redirect_uri)
      end
    end

    # Staff consent refuses it, which it can only do when told the address.
    it 'passes the address on to consent for a client nobody registered, even sent as a list' do
      application.update_columns(uid: 'https://agent.example/client.json')

      expect(authorize(resource: [resource])).to include('resource' => resource)
      expect(response.location).not_to start_with(application.redirect_uri)
    end
  end

  it 'is nothing a staff member can approve' do
    [resource, "#{resource}/"].each do |indicator|
      consent(resource: indicator)
      expect(response).to have_http_status(:unprocessable_content)

      consent(:post, resource: indicator)
      expect(response).to have_http_status(:unprocessable_content)
    end

    expect(application.access_grants).to be_empty
  end
end
