require 'spec_helper'

# The storefront hands an agent's token requests on to these endpoints. They
# serve this store's customers only: never staff, and never another store.
RSpec.describe 'Customer OAuth tokens', type: :request do
  use_record_fixtures

  let(:store) { @default_store }
  let(:customer) { spree_customers(:jane) }
  let(:api_key) { create_api_key(store: store, name: 'Storefront', key_type: 'publishable') }
  let(:resource) { 'https://shop.example/mcp' }
  let(:scope) { 'dev.ucp.shopping.order:read' }
  let(:verifier) { 'v' * 64 }
  let(:challenge) { Base64.urlsafe_encode64(Digest::SHA256.digest(verifier), padding: false) }
  let(:application) do
    store.oauth_applications.create!(name: 'Agent', redirect_uri: 'https://agent.example/cb', confidential: false)
  end

  before { stub_store_preferences(storefront_url: 'https://shop.example') }

  def call(path, key: api_key.token, headers: {}, **params)
    post "/api/v3/store/oauth/#{path}", params: { client_id: application.uid }.merge(params).compact,
                                        headers: { 'X-Spree-Api-Key' => key }.compact.merge(headers)
  end

  def code_for(owner = customer, client: application, **attributes)
    client.access_grants.create!(
      { resource_owner: owner, redirect_uri: client.redirect_uri, expires_in: 600, scopes: scope, resource: resource,
        store_id: store.id, code_challenge: challenge, code_challenge_method: 'S256' }.merge(attributes)
    ).plaintext_token
  end

  def exchange(code, **options)
    call('token', grant_type: 'authorization_code', code: code, redirect_uri: application.redirect_uri, code_verifier: verifier, **options)
  end

  def token_for(owner = customer, **attributes)
    application.access_tokens.create!(
      { resource_owner: owner, scopes: scope, expires_in: 3600, resource: resource, store_id: store.id, use_refresh_token: true }.merge(attributes)
    )
  end

  def error
    response.parsed_body['error']
  end

  describe 'exchanging' do
    it 'gives a token for the code, then another for its refresh token' do
      exchange(code_for)
      expect(response).to have_http_status(:ok)
      expect(response.headers['Cache-Control']).to include('no-store')

      call('token', grant_type: 'refresh_token', refresh_token: response.parsed_body['refresh_token'])
      expect(response).to have_http_status(:ok)

      token = Spree::OauthAccessToken.by_token(response.parsed_body['access_token'])
      expect([token.resource_owner, token.store, token.resource, token.scopes.to_s]).to eq([customer, store, resource, scope])
    end

    it 'accepts the address however it is written, and keeps one form of it' do
      exchange(code_for, resource: 'HTTPS://Shop.Example:443/mcp/')

      expect(response).to have_http_status(:ok)
      expect(Spree::OauthAccessToken.last.resource).to eq(resource)
    end

    it 'refuses to exchange for any other address' do
      [Spree::Api::Oauth.resource_identifier(:admin), 'https://attacker.example/mcp', 'urn:example:mcp'].each do |other|
        exchange(code_for, resource: other)

        expect(response).to have_http_status(:bad_request)
        expect(error).to eq('invalid_target')
      end
    end

    it 'takes the credentials of a client that has a secret' do
      client = store.oauth_applications.create!(name: 'Server', redirect_uri: application.redirect_uri, confidential: true)
      code = code_for(client: client)
      basic = ->(secret) { { 'Authorization' => "Basic #{Base64.strict_encode64("#{client.uid}:#{secret}")}" } }

      exchange(code, client_id: nil, headers: basic.call('wrong'))
      expect([error, response.headers['WWW-Authenticate']]).to match(['invalid_client', /\ABasic /])

      call('revoke', client_id: nil, token: 'any', headers: basic.call('wrong'))
      expect(response).to have_http_status(:unauthorized)
      expect(response.headers['WWW-Authenticate']).to start_with('Basic ')

      exchange(code, client_id: nil, headers: basic.call(client.plaintext_secret))
      expect(response).to have_http_status(:ok)
    end

    it 'refuses a wrong verifier, an unknown code and an unknown client' do
      exchange(code_for, code_verifier: 'w' * 64)
      expect(error).to eq('invalid_grant')

      exchange('unknown')
      expect(error).to eq('invalid_grant')

      exchange(code_for, client_id: 'unknown')
      expect(error).to eq('invalid_client')
    end

    it 'refuses malformed parameters without failing' do
      call('token', grant_type: 'authorization_code', code: ['x'])
      expect(response).to have_http_status(:bad_request)

      exchange(code_for, code_verifier: ['x'])
      expect(error).to eq('invalid_request')

      call('token', grant_type: 'password', username: 'x', password: 'y')
      expect(error).to eq('unsupported_grant_type')
    end

    it 'ends the token a code was exchanged for when the code is presented again' do
      code = code_for
      exchange(code)
      token = Spree::OauthAccessToken.by_token(response.parsed_body['access_token'])

      exchange(code)

      expect(error).to eq('invalid_grant')
      expect(token.reload).to be_revoked
    end

    it "runs the host app's hooks" do
      calls = []
      allow(Doorkeeper.config).to receive_messages(
        before_successful_authorization: ->(*) { calls << :before },
        after_successful_authorization: ->(_controller, context) { calls << context.issued_token.resource_owner }
      )

      exchange(code_for)
      expect(calls).to eq([:before, customer])
    end

    it 'takes only the content type a host app insists on' do
      allow(Doorkeeper.config).to receive(:enforce_content_type).and_return(true)

      post '/api/v3/store/oauth/token', params: { client_id: application.uid }, as: :json, headers: { 'X-Spree-Api-Key' => api_key.token }
      expect(response).to have_http_status(:unsupported_media_type)
    end

    # Answers are kept for callers who present a credential, as a client with
    # a secret does. This one would hold the token in the cache for a day.
    it 'never keeps an answer under an idempotency key' do
      allow(Rails).to receive(:cache).and_return(ActiveSupport::Cache::MemoryStore.new)
      code = code_for

      2.times { exchange(code, headers: { 'Idempotency-Key' => 'same', 'X-Spree-Token' => 'any' }) }

      expect(error).to eq('invalid_grant')
    end
  end

  describe 'whose tokens' do
    it "refuses a staff member's code and refresh token" do
      admin = spree_admin_users(:admin)
      staff = { resource: Spree::Api::Oauth.resource_identifier(:admin), scopes: 'read_products' }

      exchange(code_for(admin, **staff))
      expect(error).to eq('invalid_grant')

      call('token', grant_type: 'refresh_token', refresh_token: token_for(admin, **staff).plaintext_refresh_token)
      expect(error).to eq('invalid_grant')
    end

    it "refuses another store's code, refresh token and revocation" do
      other = create_store(name: 'Other', url: 'other.example.com', code: 'other-storefront', preferred_storefront_url: 'https://other.example')
      theirs = create_api_key(store: other, name: 'Storefront', key_type: 'publishable').token
      token = token_for

      exchange(code_for, key: theirs)
      expect(error).to eq('invalid_grant')

      call('token', key: theirs, grant_type: 'refresh_token', refresh_token: token.plaintext_refresh_token)
      expect(error).to eq('invalid_grant')

      call('revoke', key: theirs, token: token.plaintext_token)
      expect(token.reload).not_to be_revoked
    end

    it 'refuses the code and refresh token of a deleted customer' do
      deleted = create_customer(email: 'deleted@example.com')
      code = code_for(deleted)
      token = token_for(deleted)
      deleted.reload.destroy!

      exchange(code)
      expect(error).to eq('invalid_grant')

      call('token', grant_type: 'refresh_token', refresh_token: token.plaintext_refresh_token)
      expect(error).to eq('invalid_grant')
    end

    # Its owner was deleted before deletion ended the access.
    it 'refuses a live refresh token whose owner is gone' do
      deleted = create_customer(email: 'deleted@example.com')
      token = token_for(deleted)
      deleted.delete

      call('token', grant_type: 'refresh_token', refresh_token: token.plaintext_refresh_token)
      expect(error).to eq('invalid_grant')
    end

    it 'needs a publishable key, and no signed-in customer where the storefront needs one' do
      exchange(code_for, key: nil)
      expect(response).to have_http_status(:unauthorized)

      allow_any_instance_of(Spree::Channel).to receive(:storefront_access).and_return('login_required')
      exchange(code_for)
      expect(response).to have_http_status(:ok)
    end
  end

  describe 'revoking' do
    it 'ends the access by either token' do
      %i[plaintext_token plaintext_refresh_token].each do |kind|
        token = token_for
        call('revoke', token: token.public_send(kind))

        expect(response).to have_http_status(:ok)
        expect(token.reload).to be_revoked
      end
    end

    it 'ends the access a refresh replaced too' do
      replaced = token_for
      call('token', grant_type: 'refresh_token', refresh_token: replaced.plaintext_refresh_token)
      refreshed = Spree::OauthAccessToken.by_token(response.parsed_body['access_token'])

      call('revoke', token: response.parsed_body['refresh_token'])

      expect([replaced, refreshed].map { |token| token.reload.revoked? }).to all(be(true))
    end

    it 'ends a token issued before the storefront URL changed' do
      token = token_for
      stub_store_preferences(storefront_url: 'https://new.example')

      call('revoke', token: token.plaintext_refresh_token)

      expect(token.reload).to be_revoked
    end

    it 'answers an unknown token as a revoked one' do
      call('revoke', token: 'unknown')

      expect(response).to have_http_status(:ok)
    end

    it "refuses another client's token, and an unknown client" do
      token = token_for
      other = store.oauth_applications.create!(name: 'Other', redirect_uri: 'https://other.example/cb', confidential: false)

      { other.uid => 'unauthorized_client', 'unknown' => 'invalid_client' }.each do |client_id, refusal|
        call('revoke', client_id: client_id, token: token.plaintext_token)
        expect(response).to have_http_status(:bad_request)
        expect(error).to eq(refusal)
      end

      expect(token.reload).not_to be_revoked
    end
  end
end
