require 'spec_helper'

# An assistant may use the https address of its metadata document as its
# client id, so a merchant does not have to register it first.
RSpec.describe 'OAuth client ID metadata documents', type: :request do
  use_record_fixtures

  let(:store) { @default_store }
  let(:admin) { spree_admin_users(:admin) }
  let(:client_id) { 'https://agent.example/oauth/client.json' }
  let(:redirect_uri) { 'https://agent.example/callback' }
  let(:document) do
    { client_id: client_id, client_name: 'Shopping Agent', redirect_uris: [redirect_uri],
      grant_types: %w[authorization_code refresh_token], response_types: %w[code], token_endpoint_auth_method: 'none' }
  end
  let(:verifier) { 'v' * 64 }
  let(:challenge) { Base64.urlsafe_encode64(Digest::SHA256.digest(verifier), padding: false) }
  let(:headers) do
    jwt = Spree::Api::V3::TestingSupport.generate_jwt(admin, audience: Spree::Api::V3::JwtAuthentication::JWT_AUDIENCE_ADMIN)
    { 'Authorization' => "Bearer #{jwt}" }
  end

  before do
    host! 'localhost:3000'
    Doorkeeper::OAuth::ClientIdMetadataDocument.cache.clear
    allow_any_instance_of(Doorkeeper::HttpFetcher).to receive(:fetch).with(client_id) { document.to_json }
  end

  def authorize_params(**overrides)
    { client_id: client_id, redirect_uri: redirect_uri, response_type: 'code', scope: 'read_products', state: 'xyz',
      code_challenge: challenge, code_challenge_method: 'S256' }.merge(overrides)
  end

  def client
    Spree::OauthApplication.find_by(uid: client_id)
  end

  it 'is advertised by the authorization server' do
    get '/.well-known/oauth-authorization-server'

    expect(response.parsed_body['client_id_metadata_document_supported']).to be(true)
    expect(response.parsed_body['token_endpoint_auth_methods_supported']).not_to include('private_key_jwt')
  end

  it 'shows a client nobody registered on the consent screen, on its first visit' do
    get '/api/v3/admin/oauth/authorize', params: authorize_params, headers: headers

    expect(response).to have_http_status(:ok)
    expect(response.parsed_body['client_name']).to eq('agent.example: Shopping Agent')
    expect(client.store).to be_nil
  end

  it 'connects the client to the Admin API' do
    post '/api/v3/admin/oauth/authorize', params: authorize_params, headers: headers
    code = Rack::Utils.parse_query(URI.parse(response.parsed_body['redirect_uri']).query)['code']
    post '/oauth/token', params: { grant_type: 'authorization_code', code: code, client_id: client_id,
                                   redirect_uri: redirect_uri, code_verifier: verifier }
    get '/api/v3/admin/products', headers: { 'Authorization' => "Bearer #{response.parsed_body['access_token']}" }

    expect(response).to have_http_status(:ok)
  end

  # One address means the same assistant to every store, so the first store to
  # open it must not keep it from the others.
  describe 'in several stores' do
    let(:other_store) { create_store(name: 'Second', url: 'second.example.com', code: "second-#{SecureRandom.hex(4)}") }

    before { other_store.add_user(admin) }

    def approve(to_store, **overrides)
      store_headers = headers.merge('X-Spree-Store-Id' => to_store.prefixed_id)
      post '/api/v3/admin/oauth/authorize', params: authorize_params(**overrides), headers: store_headers
      expect(response).to have_http_status(:ok)
      Rack::Utils.parse_query(URI.parse(response.parsed_body['redirect_uri']).query)['code']
    end

    def connect(to_store, **overrides)
      exchange(grant_type: 'authorization_code', code: approve(to_store, **overrides), redirect_uri: redirect_uri, code_verifier: verifier)
    end

    def request_token(**params)
      post '/oauth/token', params: { client_id: client_id, **params }
    end

    def exchange(**params)
      request_token(**params)
      expect(response).to have_http_status(:ok)
      response.parsed_body
    end

    # The header names the other store, which a token must never follow.
    def store_reached_with(token, header_store)
      get '/api/v3/admin/store', headers: { 'Authorization' => "Bearer #{token}", 'X-Spree-Store-Id' => header_store.prefixed_id }
      response.parsed_body['id']
    end

    it 'connects to each, and each token opens only the store it was approved for' do
      first = connect(store, scope: 'read_settings')
      second = connect(other_store, scope: 'read_settings')

      expect(Spree::OauthApplication.where(uid: client_id).count).to eq(1)
      expect(store_reached_with(first['access_token'], other_store)).to eq(store.prefixed_id)
      expect(store_reached_with(second['access_token'], store)).to eq(other_store.prefixed_id)
    end

    # Written before such a client stopped belonging to the first store.
    it 'connects a client that still names another store' do
      connect(store)
      client.update_column(:store_id, store.id)
      connection = connect(other_store, scope: 'read_settings')

      expect(store_reached_with(connection['access_token'], store)).to eq(other_store.prefixed_id)
    end

    it 'keeps the store when a token is refreshed' do
      connection = connect(other_store, scope: 'read_settings')
      refreshed = exchange(grant_type: 'refresh_token', refresh_token: connection['refresh_token'])

      expect(store_reached_with(refreshed['access_token'], store)).to eq(other_store.prefixed_id)
    end

    it 'takes the store from the merchant, not from the request' do
      connect(store, store_id: other_store.id)

      expect(client.access_tokens.last.store).to eq(store)
    end

    it 'ends only the earlier access to the same store on connecting again' do
      connect(store)
      kept = client.access_tokens.last
      connect(other_store)
      replaced = client.access_tokens.where(store: other_store).last
      connect(other_store)

      expect(kept.reload).not_to be_revoked
      expect(replaced.reload).to be_revoked
    end

    it 'refuses a token that names no store' do
      token = connect(store, scope: 'read_settings')['access_token']
      Spree::OauthAccessToken.update_all(store_id: nil)

      get '/api/v3/admin/store', headers: { 'Authorization' => "Bearer #{token}", 'X-Spree-Store-Id' => store.prefixed_id }

      expect(response).to have_http_status(:unauthorized)
    end

    it 'refuses a code for a store deleted since, and keeps the other connections' do
      connect(store)
      kept = client.access_tokens.last
      code = approve(other_store)
      other_store.update_column(:deleted_at, Time.current)
      request_token(grant_type: 'authorization_code', code: code, redirect_uri: redirect_uri, code_verifier: verifier)

      expect(response.parsed_body['error']).to eq('invalid_grant')
      expect(kept.reload).not_to be_revoked
    end

    # An installation whose own Doorkeeper configuration does not copy it.
    it 'refuses a code whose approval recorded no store' do
      code = approve(other_store)
      client.update_column(:store_id, store.id)
      Spree::OauthAccessGrant.update_all(store_id: nil)
      request_token(grant_type: 'authorization_code', code: code, redirect_uri: redirect_uri, code_verifier: verifier)

      expect(response.parsed_body['error']).to eq('invalid_grant')
    end

    it 'is listed and revoked by each store on its own' do
      connect(store)
      connect(other_store)
      theirs = client.access_tokens.find_by!(store: other_store)
      key = { 'X-Spree-API-Key' => create_api_key(name: 'Key', store: store, scopes: ['write_all']).plaintext_token }
      tokens_path = "/api/v3/admin/oauth/applications/#{client.prefixed_id}/tokens"

      get tokens_path, headers: key
      expect(json_response['data'].pluck('id')).to contain_exactly(client.access_tokens.find_by!(store: store).prefixed_id)

      delete "#{tokens_path}/#{theirs.prefixed_id}", headers: key
      expect(response).to have_http_status(:not_found)

      client.access_tokens.where(store: store).update_all(revoked_at: Time.current)
      get '/api/v3/admin/oauth/applications', headers: key
      expect(json_response['data']).to be_empty
    end
  end

  # Nothing in the request says which store is meant.
  it 'lets the merchant choose the store in the dashboard' do
    get '/oauth/authorize', params: authorize_params

    expect(URI.parse(response.location).path).to end_with('/connect')
    expect(response.location).to include('state=xyz', CGI.escape(client_id))
    expect(response.location).not_to include(store.prefixed_id)
  end

  it 'reads the document once for a merchant who opens the screen and approves' do
    expect_any_instance_of(Doorkeeper::HttpFetcher).to receive(:fetch).once.and_return(document.to_json)

    get '/api/v3/admin/oauth/authorize', params: authorize_params, headers: headers
    post '/api/v3/admin/oauth/authorize', params: authorize_params, headers: headers

    expect(response).to have_http_status(:ok)
  end

  it 'refuses a client whose document cannot be read' do
    allow_any_instance_of(Doorkeeper::HttpFetcher).to receive(:fetch).and_raise(Doorkeeper::HttpFetcher::FetchError, 'refused')

    get '/api/v3/admin/oauth/authorize', params: authorize_params, headers: headers

    expect(response).to have_http_status(:not_found)
    expect(client).to be_nil
  end

  it 'grants nothing to a client the daily cleanup deleted during the approval' do
    allow_any_instance_of(Doorkeeper::OAuth::PreAuthorization).to receive(:authorizable?).and_wrap_original do |original|
      original.call.tap { Spree::OauthApplication.where(uid: client_id).delete_all }
    end

    post '/api/v3/admin/oauth/authorize', params: authorize_params, headers: headers

    expect(response).to have_http_status(:not_found)
    expect(Spree::OauthAccessGrant.count).to eq(0)
  end

  it 'refuses a callback the document does not list' do
    post '/api/v3/admin/oauth/authorize', params: authorize_params(redirect_uri: 'https://attacker.example/cb'), headers: headers

    expect(response).to have_http_status(:unprocessable_content)
    expect(Spree::OauthAccessGrant.where(application: client)).to be_empty
  end

  # Anyone can publish a document, so answering its callback without asking
  # the merchant first would make this address an open redirect.
  it 'never sends an unapproved client back to its own callback, nor reads its document' do
    expect_any_instance_of(Doorkeeper::HttpFetcher).not_to receive(:fetch)

    get '/oauth/authorize', params: authorize_params(resource: 'https://attacker.example/api/v3/admin')

    expect(response).to have_http_status(:found)
    expect(response.location).not_to start_with(redirect_uri)
    expect(client).to be_nil
  end

  # A write permission implies the matching read one, which the merchant sees
  # and approves with it.
  it 'connects a client whose document names a write permission only' do
    document[:scope] = 'write_products'

    post '/api/v3/admin/oauth/authorize', params: authorize_params(scope: 'write_products'), headers: headers

    expect(response).to have_http_status(:ok)
    expect(client.access_grants.last.scopes.to_a).to contain_exactly('read_products', 'write_products')
  end

  describe 'the scopes a customer grants a shopping agent' do
    let(:ucp_scopes) { Spree::Api::Oauth::UCP_SCOPES }

    it 'are offered to nobody signing in as staff' do
      ['/.well-known/oauth-authorization-server', '/api/v3/oauth/protected-resource/admin'].each do |document|
        get document
        expect(response.parsed_body['scopes_supported']).to include('read_products')
        expect(response.parsed_body['scopes_supported']).not_to include(*ucp_scopes)
      end
    end

    it 'are dropped from what a merchant approves' do
      post '/api/v3/admin/oauth/authorize', params: authorize_params(scope: ['read_products', *ucp_scopes].join(' ')), headers: headers

      expect(response).to have_http_status(:ok)
      expect(client.access_grants.last.scopes.to_a).to contain_exactly('read_products')
    end

    it 'are nothing a merchant can approve on their own' do
      post '/api/v3/admin/oauth/authorize', params: authorize_params(scope: ucp_scopes.join(' ')), headers: headers

      expect(response).to have_http_status(:unprocessable_content)
      expect(client.access_grants).to be_empty
    end
  end

  # Opening this address needs no sign-in.
  it 'limits how often one address may open the authorization endpoint' do
    allow(Rails.cache).to receive(:increment).and_return(Spree::Api::Config[:rate_limit_refresh] + 1)

    get '/oauth/authorize', params: authorize_params(resource: 'https://attacker.example/api/v3/admin')

    expect(response).to have_http_status(:too_many_requests)
    expect(response.headers['Retry-After']).to eq(Spree::Api::Config[:rate_limit_window].to_s)
    expect(client).to be_nil
  end
end
