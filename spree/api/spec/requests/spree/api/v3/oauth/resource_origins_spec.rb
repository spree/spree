require 'spec_helper'

# The Admin API is an OAuth resource only at the addresses this installation
# answers on: its configured origin, and any further origin the host app
# sets for a tunnel, a proxy or a custom domain. The path alone proves
# nothing. A client pointed at another server that answers on the same path
# would hand that server a token it could replay here.
RSpec.describe 'OAuth resource origins', type: :request do
  use_record_fixtures

  let(:store) { @default_store }
  let(:admin) { spree_admin_users(:admin) }
  let(:application) do
    store.oauth_applications.create!(name: 'Claude', redirect_uri: 'https://example.test/cb', confidential: false)
  end
  let(:verifier) { 'v' * 64 }
  let(:challenge) { Base64.urlsafe_encode64(Digest::SHA256.digest(verifier), padding: false) }
  let(:foreign) { 'https://attacker.example/api/v3/admin' }
  let(:extra_origin) { 'https://admin.example.com' }

  # Requests reach the test app at its configured origin unless a spec
  # chooses another.
  before { host! 'localhost:3000' }

  around do |example|
    original = Spree::Api::Config[:oauth_additional_origins]
    example.run
  ensure
    Spree::Api::Config[:oauth_additional_origins] = original
  end

  def authorize_params(resource: nil)
    { client_id: application.uid, redirect_uri: application.redirect_uri, response_type: 'code',
      scope: 'read_products', state: 'xyz', code_challenge: challenge,
      code_challenge_method: 'S256', resource: resource }.compact
  end

  def consent(resource: nil)
    jwt = Spree::Api::V3::TestingSupport.generate_jwt(admin, audience: Spree::Api::V3::JwtAuthentication::JWT_AUDIENCE_ADMIN)
    post '/api/v3/admin/oauth/authorize', params: authorize_params(resource: resource),
                                          headers: { 'Authorization' => "Bearer #{jwt}" }

    Rack::Utils.parse_query(URI.parse(response.parsed_body['redirect_uri']).query)['code']
  end

  def exchange(code, resource:)
    post '/oauth/token', params: { grant_type: 'authorization_code', code: code, client_id: application.uid,
                                   redirect_uri: application.redirect_uri, code_verifier: verifier,
                                   resource: resource }.compact
  end

  def token_for(resource)
    Spree::OauthAccessToken.create!(application: application, resource_owner: admin, scopes: 'read_products',
                                    expires_in: 3600, resource: resource).plaintext_token
  end

  def list_products(token)
    get '/api/v3/admin/products', headers: { 'Authorization' => "Bearer #{token}" }
  end

  def redirect_params
    Rack::Utils.parse_query(URI.parse(response.location).query)
  end

  describe 'the Admin API path on a foreign origin' do
    it 'is refused at the authorization endpoint with invalid_target, back at the client' do
      get '/oauth/authorize', params: authorize_params(resource: foreign)

      expect(response).to have_http_status(:found)
      expect(response.location).to start_with(application.redirect_uri)
      expect(redirect_params).to include('error' => 'invalid_target', 'state' => 'xyz')
    end

    it 'is never sent back to a redirect URI the client did not register' do
      get '/oauth/authorize', params: authorize_params(resource: foreign).merge(redirect_uri: 'https://evil.example/cb')

      expect(response.location).not_to start_with('https://evil.example')
    end

    it 'is refused at the token endpoint with invalid_target' do
      code = consent

      exchange(code, resource: foreign)

      expect(response).to have_http_status(:bad_request)
      expect(response.parsed_body['error']).to eq('invalid_target')
    end

    it 'fails the audience check on use' do
      list_products(token_for(foreign))

      expect(response).to have_http_status(:unauthorized)
    end
  end

  describe 'an origin the host app configures beside its own' do
    before { Spree::Api::Config[:oauth_additional_origins] = [extra_origin] }

    it 'is passed on to consent by the authorization endpoint' do
      get '/oauth/authorize', params: authorize_params(resource: "#{extra_origin}/api/v3/admin")

      expect(response.location).not_to start_with(application.redirect_uri)
    end

    it 'is bound into the grant and the token, which the Admin API accepts' do
      resource = "#{extra_origin}/api/v3/admin"
      exchange(consent(resource: resource), resource: resource)

      expect(response).to have_http_status(:ok)
      expect(Spree::OauthAccessToken.last.resource).to eq(resource)

      list_products(response.parsed_body['access_token'])

      expect(response).to have_http_status(:ok)
    end

    it 'is named by the discovery documents when asked there' do
      host! 'admin.example.com'
      https!

      get '/api/v3/oauth/protected-resource/admin'
      expect(response.parsed_body['resource']).to eq("#{extra_origin}/api/v3/admin")

      get '/.well-known/oauth-authorization-server'
      expect(response.parsed_body['token_endpoint']).to eq("#{extra_origin}/oauth/token")
    end

    it 'is not something a request can name for itself' do
      host! 'attacker.example'
      https!

      get '/api/v3/oauth/protected-resource/admin'
      expect(response.parsed_body['resource']).to eq("#{Spree::Api::Oauth.application_origin}/api/v3/admin")

      get '/.well-known/oauth-authorization-server'
      expect(response.parsed_body['token_endpoint']).to start_with(Spree::Api::Oauth.application_origin)
    end

    it 'leaves a foreign origin refused' do
      list_products(token_for(foreign))

      expect(response).to have_http_status(:unauthorized)
    end
  end
end
