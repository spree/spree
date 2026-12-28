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
    post '/oauth/token',
         params: { grant_type: 'authorization_code', code: code, client_id: application.uid,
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

    it 'names the storefront, as its own authorization server, and the customer scopes only' do
      discover

      expect(response).to have_http_status(:ok)
      expect(response.parsed_body).to include(
        'resource' => resource,
        'authorization_servers' => ['https://shop.example'],
        'scopes_supported' => Spree::Api::Oauth::UCP_SCOPES
      )
    end

    it 'names the storefront whichever host is asked' do
      host! 'attacker.example'
      discover

      expect(response.parsed_body).to include('resource' => resource, 'authorization_servers' => ['https://shop.example'])
    end

    it 'is not found while the store has no storefront URL, whatever origins it allows' do
      stub_store_preferences(storefront_url: nil)
      store.allowed_origins.create!(origin: 'https://other.example')

      discover

      expect(response).to have_http_status(:not_found)
    end
  end

  describe "the store's authorization server document" do
    let(:api_key) { create_api_key(store: store, name: 'Storefront', key_type: 'publishable') }

    def describe_server(key = api_key.token)
      get '/api/v3/oauth/authorization-server/store', headers: { 'X-Spree-Api-Key' => key }.compact
    end

    it 'is the storefront, at every address, offering customer scopes only' do
      describe_server

      expect(response.parsed_body).to include(
        'issuer' => 'https://shop.example',
        'authorization_endpoint' => 'https://shop.example/account/authorize',
        'token_endpoint' => 'https://shop.example/oauth/token',
        'revocation_endpoint' => 'https://shop.example/oauth/revoke',
        'scopes_supported' => Spree::Api::Oauth::UCP_SCOPES,
        'response_modes_supported' => ['query'],
        'code_challenge_methods_supported' => ['S256'],
        'authorization_response_iss_parameter_supported' => true,
        'client_id_metadata_document_supported' => true
      )
      expect(response.body).not_to include(Spree::Api::Oauth.application_origin)
    end

    it 'needs a valid publishable key and a storefront URL' do
      [nil, 'pk_unknown'].each do |key|
        describe_server(key)
        expect(response).to have_http_status(:unauthorized)
      end

      stub_store_preferences(storefront_url: nil)
      describe_server
      expect(response).to have_http_status(:not_found)
    end
  end

  describe "the installation's own token endpoint" do
    it "refuses a customer's code and refresh token, which stay usable at the storefront" do
      exchange(code_for(customer, resource: resource))
      expect(response).to have_http_status(:bad_request)
      expect(response.parsed_body['error']).to eq('invalid_grant')

      token = application.access_tokens.create!(
        resource_owner: customer, scopes: scope, expires_in: 3600, resource: resource, use_refresh_token: true
      )
      post '/oauth/token', params: { grant_type: 'refresh_token', refresh_token: token.plaintext_refresh_token, client_id: application.uid }
      expect(response.parsed_body['error']).to eq('invalid_grant')
      expect(token.reload).not_to be_revoked
    end

    it "neither describes nor ends a customer's token" do
      token = application.access_tokens.create!(resource_owner: customer, scopes: scope, expires_in: 3600, resource: resource)
      staff = application.access_tokens.create!(
        resource_owner: admin, scopes: 'read_products', expires_in: 3600, resource: Spree::Api::Oauth.resource_identifier(:admin)
      )

      { token => false, staff => true }.each do |presented, known|
        get '/oauth/token/info', headers: { 'Authorization' => "Bearer #{presented.plaintext_token}" }
        expect(response).to have_http_status(known ? :ok : :unauthorized)

        post '/oauth/introspect', params: { token: presented.plaintext_token, client_id: application.uid }
        expect(response.parsed_body['active']).to be(known)

        post '/oauth/revoke', params: { token: presented.plaintext_token, client_id: application.uid }
        expect(response).to have_http_status(:ok)
        expect(presented.reload.revoked?).to be(known)
      end
    end

    it "ends the access a refresh replaced when a staff member's refresh token is revoked" do
      replaced = application.access_tokens.create!(
        resource_owner: admin, scopes: 'read_products', expires_in: 3600, use_refresh_token: true,
        resource: Spree::Api::Oauth.resource_identifier(:admin)
      )
      post '/oauth/token', params: { grant_type: 'refresh_token', refresh_token: replaced.plaintext_refresh_token, client_id: application.uid }
      post '/oauth/revoke', params: { token: response.parsed_body['refresh_token'], client_id: application.uid }

      expect(response).to have_http_status(:ok)
      expect(replaced.reload).to be_revoked
    end

    it 'refuses a malformed verifier without failing' do
      code = code_for(admin, resource: Spree::Api::Oauth.resource_identifier(:admin), scopes: 'read_products')
      post '/oauth/token', params: { grant_type: 'authorization_code', code: code, client_id: application.uid,
                                     redirect_uri: application.redirect_uri, code_verifier: ['x'] }

      expect(response.parsed_body['error']).to eq('invalid_request')
    end

    it "refuses a staff member's code asked for as the storefront's" do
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

    # A shopper has no staff account to sign in to, and the storefront is the
    # server that signs them in.
    it 'refuses a request for a customer account' do
      [{ resource: resource, scope: scope }, { resource: "#{resource}/" },
       { resource: [resource], scope: "read_products #{scope}" }, { scope: scope }].each do |request|
        expect(authorize(**request)).to include('error' => 'invalid_target', 'state' => 'xyz')
        expect(response.location).to start_with(application.redirect_uri)

        # Anyone can publish a document, so its callback is not redirected to.
        authorize(client_id: document_client, **request)
        expect(response).to have_http_status(:bad_request)
      end
    end

    it 'leaves staff sign-in alone' do
      [{ scope: 'read_products' }, {}, { scope: "read_products #{scope}" },
       { scope: "read_products #{scope}", resource: Spree::Api::Oauth.resource_identifier(:admin) }].each do |request|
        authorize(**request)
        expect(response.location).to include("/#{store.prefixed_id}/oauth/authorize?")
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
