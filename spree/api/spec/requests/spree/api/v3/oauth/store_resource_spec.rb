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
    allow(Spree::Store).to receive(:with_storefront_url).with(anything).and_return(nil)
    allow(Spree::Store).to receive(:with_storefront_url).with('https://shop.example').and_return(store)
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
    let(:api_key) { create_api_key(store: store, name: 'Storefront', key_type: 'publishable') }

    def discover(key = api_key.token)
      get '/api/v3/oauth/protected-resource/store', headers: { 'X-Spree-Api-Key' => key }.compact
    end

    it 'is refused without a valid publishable key, never answered for the default store' do
      [nil, 'pk_unknown'].each do |key|
        discover(key)

        expect(response).to have_http_status(:unauthorized)
        expect(response.parsed_body).not_to have_key('resource')
      end
    end

    it "is the key's store" do
      other = create_store(name: 'Other', url: 'other.example.com', code: 'other-storefront', preferred_storefront_url: 'https://other.example')

      discover(create_api_key(store: other, name: 'Storefront', key_type: 'publishable').token)

      expect(response.parsed_body['resource']).to eq('https://other.example/mcp')
    end

    it 'names the storefront, this authorization server and the customer scopes only' do
      discover

      expect(response).to have_http_status(:ok)
      expect(response.parsed_body).to include(
        'resource' => resource,
        'authorization_servers' => [Spree::Api::Oauth.application_origin],
        'scopes_supported' => Spree::Api::Oauth::UCP_SCOPES
      )
    end

    it 'names the storefront whichever host is asked' do
      host! 'attacker.example'
      discover

      expect(response.parsed_body['resource']).to eq(resource)
    end

    it 'never names the host asked as the authorization server' do
      allow(Doorkeeper.config).to receive(:issuer).and_return(nil)
      host! 'attacker.example'

      discover
      expect(response.parsed_body['authorization_servers']).to eq([Spree::Api::Oauth.application_origin])

      allow(Spree::Api::Oauth).to receive(:application_origins).and_return([])
      discover
      expect(response).to have_http_status(:not_found)
    end

    it 'is not found while the store has no storefront URL, whatever origins it allows' do
      stub_store_preferences(storefront_url: nil)
      store.allowed_origins.create!(origin: 'https://other.example')

      discover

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
    let(:document_client) { 'https://agent.example/client.json' }

    def authorize(**params)
      get '/oauth/authorize', params: { client_id: application.uid, redirect_uri: application.redirect_uri,
                                        response_type: 'code', state: 'xyz' }.merge(params)

      Rack::Utils.parse_query(URI.parse(response.location).query) if response.redirect?
    end

    it 'sends the browser to the storefront, however the client sends the address' do
      [resource, "#{resource}/", [resource]].each do |requested|
        query = authorize(resource: requested, scope: scope, evil: 'x')

        expect(response.location).to start_with('https://shop.example/account/authorize?')
        expect(query).to include('client_id' => application.uid, 'state' => 'xyz', 'scope' => scope)
        expect(query['resource']).to eq(Array(requested).first)
        expect(query).not_to have_key('evil')
      end
    end

    it 'takes a customer scope for a request for the storefront when no address is named' do
      authorize(scope: "read_products #{scope}")

      expect(response.location).to start_with('https://shop.example/account/authorize?')
    end

    it 'leaves staff sign-in alone' do
      authorize(scope: 'read_products')
      expect(response.location).to include("/#{store.prefixed_id}/oauth/authorize?")

      authorize(scope: "read_products #{scope}", resource: Spree::Api::Oauth.resource_identifier(:admin))
      expect(response.location).to include("/#{store.prefixed_id}/oauth/authorize?")
    end

    it 'sends a client nobody registered to the storefront it names' do
      authorize(client_id: document_client, resource: resource)

      expect(response.location).to start_with('https://shop.example/account/authorize?')
    end

    # A shopper has no staff account to sign in to.
    it 'refuses a customer request for an address no store has, instead of opening staff sign-in' do
      expect(authorize(resource: 'https://unknown.example/mcp', scope: scope)).to include('error' => 'invalid_target')

      [scope, "read_products #{scope}", nil].each do |requested|
        authorize(client_id: document_client, resource: 'https://unknown.example/mcp', scope: requested)
        expect(response).to have_http_status(:bad_request)
      end
    end

    describe 'without a storefront URL' do
      before do
        stub_store_preferences(storefront_url: nil)
        allow(Spree::Store).to receive(:with_storefront_url).and_return(nil)
      end

      it 'answers a registered client that it cannot be done' do
        expect(authorize(scope: scope)).to include('error' => 'invalid_target', 'state' => 'xyz')
        expect(response.location).to start_with(application.redirect_uri)
      end

      # Anyone can publish a document, so its callback is not redirected to.
      it 'tells the browser, not a client nobody registered' do
        authorize(client_id: document_client, scope: scope)

        expect(response).to have_http_status(:bad_request)
      end

      it 'still opens staff sign-in for a client that asks for every scope' do
        authorize(scope: "read_products #{scope}")

        expect(response.location).to include("/#{store.prefixed_id}/oauth/authorize?")
      end
    end

    describe 'with several stores' do
      let!(:other) { create_store(name: 'Other', url: 'other.example.com', code: 'other-storefront', preferred_storefront_url: 'https://other.example') }

      before do
        allow(Spree::Store).to receive(:with_storefront_url).with('https://other.example').and_return(other)
      end

      it 'opens the storefront named, never the default one' do
        authorize(client_id: document_client, resource: 'https://other.example/mcp')
        expect(response.location).to start_with('https://other.example/account/authorize?')

        authorize(client_id: document_client, scope: scope)
        expect(response).to have_http_status(:bad_request)
      end

      it 'keeps a registered client to its own store' do
        expect(authorize(resource: 'https://other.example/mcp')).to include('error' => 'invalid_target')
      end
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
