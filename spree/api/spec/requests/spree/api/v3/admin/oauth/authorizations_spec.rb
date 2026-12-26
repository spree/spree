require 'spec_helper'

# Consent is where a person hands part of their authority to an agent. The
# whole arrangement rests on that being a narrowing, so the ceiling is the
# server's to apply — a client that asks for more, or a browser driven to
# post more, must not get it.
RSpec.describe 'Admin OAuth consent', type: :request do
  use_record_fixtures

  let(:store) { @default_store }

  # An OAuth resource is accepted only at the installation's own address, so
  # requests reach the test app there rather than at www.example.com.
  before { host! 'localhost:3000' }

  let(:application) do
    store.oauth_applications.create!(
      name: 'Claude', redirect_uri: 'https://example.test/cb', confidential: false
    )
  end
  let(:challenge) { Base64.urlsafe_encode64(Digest::SHA256.digest('v' * 64), padding: false) }

  # May connect an agent, and holds products beyond that. Nothing this role
  # could cancel, refund or configure — which is what a grant must refuse to
  # hand over however broadly the client asked.
  let(:staffer) do
    Spree.admin_user_class.create!(email: 'staffer@example.com', password: 'secret123').tap do |user|
      role = Spree::Role.create!(
        name: "products-only-#{SecureRandom.hex(4)}",
        permissions: %w[write_oauth_applications read_products],
        resource: store
      )
      Spree::RoleUser.create!(user: user, role: role)
    end
  end

  # Holds products but not the right to connect anything.
  let(:staffer_without_agents) do
    Spree.admin_user_class.create!(email: 'no-agents@example.com', password: 'secret123').tap do |user|
      role = Spree::Role.create!(name: "no-agents-#{SecureRandom.hex(4)}", permissions: %w[read_products], resource: store)
      Spree::RoleUser.create!(user: user, role: role)
    end
  end

  def authorize_params(scope:)
    {
      client_id: application.uid, redirect_uri: application.redirect_uri,
      response_type: 'code', scope: scope,
      code_challenge: challenge, code_challenge_method: 'S256'
    }
  end

  def jwt_for(user)
    Spree::Api::V3::TestingSupport.generate_jwt(
      user, audience: Spree::Api::V3::JwtAuthentication::JWT_AUDIENCE_ADMIN
    )
  end

  def approve(user, scope:)
    post '/api/v3/admin/oauth/authorize',
         params: authorize_params(scope: scope),
         headers: { 'Authorization' => "Bearer #{jwt_for(user)}" }
  end

  describe 'a scope the approver does not hold' do
    # A grant is a standing ceiling that outlives the moment it was given, so
    # recording more than the person held would widen on its own the day they
    # are promoted — without anyone approving anything.
    it 'is cut from the grant rather than recorded' do
      approve(staffer, scope: 'write_orders write_settings read_products')

      expect(response).to have_http_status(:ok)
      expect(Spree::OauthAccessGrant.order(:id).last.scopes.to_a).to contain_exactly('read_products')
    end

    # Asking only for what this person cannot grant leaves nothing to grant.
    # Minting a token then would tell the client it had connected while the
    # merchant sees an application listed as connected that can do nothing.
    it 'leaves nothing to grant, and the request is refused' do
      expect { approve(staffer, scope: 'write_orders write_settings') }.
        not_to change(Spree::OauthAccessGrant, :count)

      expect(response).to have_http_status(:unprocessable_content)
    end

    it 'is not offered on the consent screen either' do
      get '/api/v3/admin/oauth/authorize',
          params: authorize_params(scope: 'write_orders read_products'),
          headers: { 'Authorization' => "Bearer #{jwt_for(staffer)}" }

      body = JSON.parse(response.body)
      expect(body['grantable_scopes']).to contain_exactly('read_products')
      expect(body['grantable_scopes']).not_to include('write_orders')
    end
  end

  # Handing a third party a standing credential to the store is its own
  # permission. A staffer who cannot revoke an agent cannot connect one.
  # A client sent to another server that answers on the same path would pass
  # the token it receives to that server, which could replay it here.
  describe 'a resource on an origin this installation does not answer on' do
    it 'is refused before the merchant is asked' do
      get '/api/v3/admin/oauth/authorize',
          params: authorize_params(scope: 'read_products').merge(resource: 'https://attacker.example/api/v3/admin'),
          headers: { 'Authorization' => "Bearer #{jwt_for(staffer)}" }

      expect(response).to have_http_status(:unprocessable_content)
    end

    it 'grants nothing when approved anyway' do
      post '/api/v3/admin/oauth/authorize',
           params: authorize_params(scope: 'read_products').merge(resource: 'https://attacker.example/api/v3/admin'),
           headers: { 'Authorization' => "Bearer #{jwt_for(staffer)}" }

      expect(response).to have_http_status(:unprocessable_content)
      expect(Spree::OauthAccessGrant.where(application: application)).to be_empty
    end

    it 'binds the grant to this installation when the client names it' do
      post '/api/v3/admin/oauth/authorize',
           params: authorize_params(scope: 'read_products').merge(resource: 'http://localhost:3000/api/v3/admin'),
           headers: { 'Authorization' => "Bearer #{jwt_for(staffer)}" }

      expect(response).to have_http_status(:ok)
      expect(Spree::OauthAccessGrant.where(application: application).last.resource).to eq('http://localhost:3000/api/v3/admin')
    end

    # The token request repeats the indicator, and Doorkeeper compares it
    # with the grant character for character.
    it 'keeps the address as the client wrote it' do
      post '/api/v3/admin/oauth/authorize',
           params: authorize_params(scope: 'read_products').merge(resource: 'HTTP://LocalHost:3000/api/v3/admin'),
           headers: { 'Authorization' => "Bearer #{jwt_for(staffer)}" }

      expect(Spree::OauthAccessGrant.where(application: application).last.resource).to eq('HTTP://LocalHost:3000/api/v3/admin')
    end
  end

  it 'refuses a staffer who may not connect agents' do
    expect { approve(staffer_without_agents, scope: 'read_products') }.
      not_to change(Spree::OauthAccessGrant, :count)

    expect(response).to have_http_status(:forbidden)
  end

  # A scope governing credentials rather than commerce is not offered, and
  # the MCP spec tells a client to request everything it was once told
  # about — so refusing the whole request would lock out any client that
  # discovered the catalogue before a scope was withdrawn.
  describe 'a scope this server does not offer' do
    it 'is dropped rather than failing the request' do
      admin = spree_admin_users(:admin)

      approve(admin, scope: 'read_products write_api_keys read_staff')

      expect(response).to have_http_status(:ok)
      expect(Spree::OauthAccessGrant.order(:id).last.scopes.to_a).to contain_exactly('read_products')
    end
  end

  # The install template registers a host's scopes in an `after_initialize`
  # block, which runs after the engine's own. A scope registered that late is
  # advertised in discovery, so a client asking for everything it was offered
  # has to be able to get it.
  describe 'a scope registered after boot' do
    before do
      Spree.permissions.register_scope(:oauth_spec_widgets, group: :catalog, resources: -> { [Spree::Product] })
    end

    after { Spree.permissions.unregister_scope(:oauth_spec_widgets) }

    it 'is advertised by the authorization server' do
      get '/.well-known/oauth-authorization-server'

      expect(response.parsed_body['scopes_supported']).to include('read_oauth_spec_widgets', 'write_oauth_spec_widgets')
    end

    it 'can be requested alongside every other offered scope' do
      admin = spree_admin_users(:admin)

      get '/api/v3/admin/oauth/authorize',
          params: authorize_params(scope: Spree::Api::Oauth.staff_scope_keys.join(' ')),
          headers: { 'Authorization' => "Bearer #{jwt_for(admin)}" }

      expect(response).to have_http_status(:ok)
      expect(response.parsed_body['grantable_scopes']).to include('read_oauth_spec_widgets', 'write_oauth_spec_widgets')
    end

    it 'can be granted' do
      approve(spree_admin_users(:admin), scope: 'read_products write_oauth_spec_widgets')

      expect(response).to have_http_status(:ok)
      expect(Spree::OauthAccessGrant.order(:id).last.scopes.to_a).
        to contain_exactly('read_products', 'read_oauth_spec_widgets', 'write_oauth_spec_widgets')
    end
  end

  # A host's own `doorkeeper.rb` may name scopes outside the catalog, and
  # reading the catalog live must not discard them.
  describe "a scope the host's Doorkeeper configuration names" do
    around do |example|
      config = Doorkeeper.config
      previous = config.instance_variable_get(:@optional_scopes)
      begin
        config.instance_variable_set(:@optional_scopes, Doorkeeper::OAuth::Scopes.from_array(%w[openid]))
        example.run
      ensure
        config.instance_variable_set(:@optional_scopes, previous)
      end
    end

    it 'is offered beside the catalog' do
      expect(Doorkeeper.config.scopes.to_a).to include('openid', 'read_products')
    end
  end

  # There is no default scope: a client learns what to ask for from discovery,
  # and one that skipped it would otherwise be granted a policy nobody chose.
  #
  # Doorkeeper words the refusal itself, and 6.0 words it differently from
  # its release candidates ("missing parameter" became "invalid scope"), so
  # the spec holds the refusal rather than the wording.
  it 'refuses a request that names no scope' do
    expect do
      get '/api/v3/admin/oauth/authorize',
          params: authorize_params(scope: nil).compact,
          headers: { 'Authorization' => "Bearer #{jwt_for(spree_admin_users(:admin))}" }
    end.not_to change(Spree::OauthAccessGrant, :count)

    expect(response).to have_http_status(:unprocessable_content)
    expect(response.parsed_body.dig('error', 'message')).to match(/scope/i)
  end

  # The merchant may hand over less than was asked for; that choice has to
  # survive, or the checkboxes are decoration.
  it 'honours a narrower selection than the client requested' do
    admin = spree_admin_users(:admin)

    approve(admin, scope: 'read_products')

    expect(Spree::OauthAccessGrant.order(:id).last.scopes.to_a).to contain_exactly('read_products')
  end

  # RFC 9207. The dashboard follows this redirect as given, so the issuer has
  # to be in it for a client to tell which server sent the code.
  describe 'the redirect back to the client' do
    def redirect_params
      Rack::Utils.parse_query(URI.parse(response.parsed_body['redirect_uri']).query)
    end

    it 'names the issuer alongside the code' do
      approve(spree_admin_users(:admin), scope: 'read_products')

      expect(redirect_params['code']).to be_present
      expect(redirect_params['iss']).to eq(Spree::Api::Oauth.application_origin)
    end

    it 'names the issuer when the merchant denies' do
      delete '/api/v3/admin/oauth/authorize',
             params: authorize_params(scope: 'read_products'),
             headers: { 'Authorization' => "Bearer #{jwt_for(spree_admin_users(:admin))}" }

      expect(redirect_params['error']).to eq('access_denied')
      expect(redirect_params['iss']).to eq(Spree::Api::Oauth.application_origin)
    end

    it 'still sends the denial when the address the client asked for is no longer served' do
      delete '/api/v3/admin/oauth/authorize',
             params: authorize_params(scope: 'read_products').merge(resource: 'https://retired.example/api/v3/admin'),
             headers: { 'Authorization' => "Bearer #{jwt_for(spree_admin_users(:admin))}" }

      expect(response).to have_http_status(:ok)
      expect(redirect_params['error']).to eq('access_denied')
    end
  end
end
