require 'spec_helper'

# A customer hands an agent access to their own account in this store, and to
# nothing else: never a staff permission, another store or an address this
# store does not serve.
RSpec.describe 'Customer OAuth consent', type: :request do
  use_record_fixtures

  let(:store) { @default_store }
  let(:customer) { create_customer(email: 'consenting@example.com') }
  let(:api_key) { create_api_key(store: store, name: 'Storefront', key_type: 'publishable') }
  let(:resource) { 'https://shop.example/mcp' }
  let(:scope) { 'dev.ucp.shopping.order:read dev.ucp.shopping.cart:manage' }
  let(:verifier) { 'v' * 64 }
  let(:challenge) { Base64.urlsafe_encode64(Digest::SHA256.digest(verifier), padding: false) }
  let(:application) do
    store.oauth_applications.create!(name: 'Agent', redirect_uri: 'https://agent.example/cb', confidential: false)
  end
  let(:jwt) { Spree::Api::V3::TestingSupport.generate_jwt(customer) }

  before do
    host! 'localhost:3000'
    stub_store_preferences(storefront_url: 'https://shop.example')
  end

  def consent(action, bearer: jwt, key: api_key.token, **params)
    public_send(action, '/api/v3/store/oauth/authorize',
                params: { client_id: application.uid, redirect_uri: application.redirect_uri, response_type: 'code',
                          state: 'xyz', scope: scope, resource: resource,
                          code_challenge: challenge, code_challenge_method: 'S256' }.merge(params),
                headers: { 'X-Spree-Api-Key' => key, 'Authorization' => ("Bearer #{bearer}" if bearer) }.compact)
  end

  def redirect_query
    Rack::Utils.parse_query(URI.parse(response.parsed_body['redirect_uri']).query)
  end

  def grants
    Spree::OauthAccessGrant.where(resource_owner: customer)
  end

  def exchange(code)
    post '/api/v3/store/oauth/token',
         params: { grant_type: 'authorization_code', code: code, client_id: application.uid,
                   redirect_uri: application.redirect_uri, code_verifier: verifier },
         headers: { 'X-Spree-Api-Key' => api_key.token }
  end

  it 'describes what the client asks for' do
    consent(:get)

    expect(response).to have_http_status(:ok)
    expect(response.parsed_body).to eq(
      'client_name' => 'Agent', 'scopes' => scope.split, 'resource' => resource, 'redirect_uri' => application.redirect_uri
    )
  end

  it 'gives the client a token for this customer, this store and the storefront address' do
    consent(:post)
    expect(redirect_query).to include('state' => 'xyz', 'code' => be_present, 'iss' => 'https://shop.example')

    exchange(redirect_query['code'])

    expect(response).to have_http_status(:ok)
    token = Spree::OauthAccessToken.last
    expect([token.resource_owner, token.store, token.resource]).to eq([customer, store, resource])
    expect(token.scopes.to_a).to match_array(scope.split)
  end

  it 'opens nothing in the Admin API' do
    consent(:post)
    exchange(redirect_query['code'])

    get '/api/v3/admin/orders', headers: { 'Authorization' => "Bearer #{response.parsed_body['access_token']}" }

    expect(response).to have_http_status(:unauthorized)
  end

  it 'answers the client that the customer declined' do
    consent(:delete)

    expect(redirect_query).to include('error' => 'access_denied', 'state' => 'xyz', 'iss' => 'https://shop.example')
    expect(grants).to be_empty
  end

  it 'drops staff permissions, and refuses a request that asks for nothing else' do
    consent(:post, scope: "write_orders #{scope} read_products")
    expect(grants.last.scopes.to_a).to match_array(scope.split)

    ['write_orders read_products', ''].each do |requested|
      expect { consent(:post, scope: requested) }.not_to change(grants, :count)
      expect(response).to have_http_status(:unprocessable_content)
    end
  end

  it 'refuses an address that is not this storefront' do
    [Spree::Api::Oauth.resource_identifier(:admin), 'https://attacker.example/mcp', "#{resource} https://attacker.example/mcp"].each do |other|
      consent(:post, resource: other)
      expect(response).to have_http_status(:unprocessable_content)
    end

    expect(grants).to be_empty
  end

  it 'binds the grant to the storefront when the client names no address' do
    consent(:post, resource: nil)

    expect(grants.last.resource).to eq(resource)
  end

  it 'refuses every request while the store has no storefront URL' do
    stub_store_preferences(storefront_url: nil)
    consent(:post, resource: nil)

    expect(response).to have_http_status(:unprocessable_content)
    expect(grants).to be_empty
  end

  it "does not know another store's registered client" do
    other = create_store(name: 'Other', url: 'other.example.com', code: 'other-storefront')
    client = other.oauth_applications.create!(name: 'Theirs', redirect_uri: application.redirect_uri, confidential: false)

    consent(:post, client_id: client.uid)

    expect(response).to have_http_status(:not_found)
  end

  it 'connects a client nobody registered, naming where it comes from' do
    client_id = 'https://agent.example/client.json'
    Doorkeeper::OAuth::ClientIdMetadataDocument.cache.clear
    allow_any_instance_of(Doorkeeper::HttpFetcher).to receive(:fetch).with(client_id).and_return(
      { client_id: client_id, client_name: 'Shopping Agent', redirect_uris: [application.redirect_uri],
        grant_types: %w[authorization_code refresh_token], response_types: %w[code], token_endpoint_auth_method: 'none' }.to_json
    )

    consent(:get, client_id: client_id)
    expect(response.parsed_body['client_name']).to eq('agent.example: Shopping Agent')

    consent(:post, client_id: client_id)
    expect(grants.last.store).to eq(store)
  end

  describe 'who may approve' do
    it 'needs a signed-in customer and a publishable key' do
      consent(:post, bearer: nil)
      expect(response).to have_http_status(:unauthorized)

      consent(:post, key: nil)
      expect(response).to have_http_status(:unauthorized)
    end

    it 'refuses a staff member' do
      staff = Spree::Api::V3::TestingSupport.generate_jwt(
        spree_admin_users(:admin), audience: Spree::Api::V3::JwtAuthentication::JWT_AUDIENCE_ADMIN
      )

      expect { consent(:post, bearer: staff) }.not_to change(Spree::OauthAccessGrant, :count)
      expect(response).to have_http_status(:unauthorized)
    end

    it "refuses an agent's own token" do
      consent(:post)
      exchange(redirect_query['code'])

      expect { consent(:post, bearer: response.parsed_body['access_token']) }.not_to change(grants, :count)
      expect(response).to have_http_status(:unauthorized)
    end

    it 'refuses a session from before staff changed the email' do
      jwt
      customer.changed_by_staff = true
      customer.update!(email: 'rightful@example.com')

      consent(:post)

      expect(response).to have_http_status(:unauthorized)
      expect(grants).to be_empty
    end

    it 'refuses a session from before a password change' do
      jwt
      customer.update!(password: 'another-secret', password_confirmation: 'another-secret')
      consent(:post)

      expect(response).to have_http_status(:unauthorized)
      expect(grants).to be_empty
    end
  end
end
