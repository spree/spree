require 'spec_helper'

# The endpoint, from the header down. A request spec rather than a controller
# spec because the unit under test is the whole request: the credential, the
# store it selects, and a JSON-RPC body that never touches a view.
RSpec.describe 'Admin MCP endpoint', type: :request do
  use_record_fixtures

  let(:store) { @default_store }
  let(:admin) { spree_admin_users(:admin) }
  let(:scopes) { 'write_all' }
  let(:application) do
    store.oauth_applications.create!(
      name: 'Probe', redirect_uri: 'https://example.test/callback', confidential: false
    )
  end
  # What consent mints for an MCP client: the MCP endpoint and the Admin API,
  # because a tool call dispatches to an Admin API operation as the same
  # grant. A token naming only one surface is exercised below.
  let(:resource) { Spree::Api::Oauth.resource_identifier(:admin) }
  let(:token) { oauth_token(scopes: scopes) }

  before { Spree::Api::Oauth.register_resource(:mcp, '/api/v3/admin/mcp') }

  # An OAuth resource is accepted only at the installation's own address, so
  # requests reach the test app there rather than at www.example.com.
  before { host! 'localhost:3000' }

  def oauth_token(scopes:, audience: resource, owner: admin, application: self.application)
    Spree::OauthAccessToken.create!(
      application: application, resource_owner: owner,
      scopes: Array(scopes).join(' '), expires_in: 2.hours.to_i, resource: audience
    ).plaintext_token
  end

  def post_rpc(method, params = nil, headers: {}, id: 1)
    message = { jsonrpc: '2.0', id: id, method: method }
    message[:params] = params if params

    post '/api/v3/admin/mcp', params: message.to_json,
                              headers: { 'CONTENT_TYPE' => 'application/json' }.merge(headers)
    JSON.parse(response.body)
  end

  def post_with_token(raw_token, method = 'tools/list', params = nil)
    post_rpc(method, params, headers: { 'Authorization' => "Bearer #{raw_token}" })
  end

  # An agent acts for a person, so the only credential this endpoint takes is
  # that person's grant. A secret key authenticates the rest of the Admin API
  # and the CLI; here it would be a standing credential with nobody behind
  # it, naming neither who approved the agent nor what they allowed.
  describe 'authentication' do
    it 'accepts an OAuth token' do
      body = post_with_token(token)

      expect(response).to have_http_status(:ok)
      expect(body['result']['tools']).to be_present
    end

    it 'refuses a secret API key in the Admin API header' do
      api_key = create_api_key(name: 'API key 1', store: store, scopes: ['write_all'])

      post_rpc('tools/list', headers: { 'X-Spree-API-Key' => api_key.plaintext_token })

      expect(response).to have_http_status(:unauthorized)
    end

    it 'refuses a secret API key as a bearer token' do
      api_key = create_api_key(name: 'API key 2', store: store, scopes: ['write_all'])

      post_with_token(api_key.plaintext_token)

      expect(response).to have_http_status(:unauthorized)
    end

    # Whoever helps a client connect needs to know why it was turned away;
    # a first request with no token is how a client discovers sign-in.
    it 'records why a client was turned away' do
      reasons = []
      subscriber = Object.new.tap do |object|
        object.define_singleton_method(:emit) { |event| reasons << event[:payload][:reason] if event[:name] == 'spree.mcp.unauthorized' }
      end
      Rails.event.subscribe(subscriber)

      post_rpc('tools/list')
      post_with_token('not-a-token')

      expect(reasons).to eq(%w[no_token invalid_token])
    ensure
      Rails.event.unsubscribe(subscriber)
    end

    # Deactivation revokes the account's tokens; this is the check that
    # still refuses one that survived, as on the rest of the Admin API.
    context 'when the owner has been deactivated without the token being revoked' do
      before do
        token
        admin.update_column(:deactivated_at, Time.current)
      end

      it 'refuses to list tools' do
        post_with_token(token)

        expect(response).to have_http_status(:unauthorized)
      end

      # Product status moves run in this process, not through the Admin API,
      # so the endpoint's own check is the only thing between the token and
      # the write.
      it 'refuses an in-process write' do
        product = spree_products(:shirt).tap { |product| product.update!(status: 'active') }

        post_with_token(token, 'tools/call', { name: 'products_archive', arguments: { 'product' => product.prefixed_id } })

        expect(response).to have_http_status(:unauthorized)
        expect(product.reload.status).to eq('active')
      end
    end

    # Parsing the bearer header must not backtrack: this header arrives
    # unauthenticated, so a pathological value is free to send.
    it 'parses a bearer header of many spaces without stalling' do
      started = Process.clock_gettime(Process::CLOCK_MONOTONIC)
      post_rpc('tools/list', headers: { 'Authorization' => "Bearer #{' ' * 50_000}x" })
      elapsed = Process.clock_gettime(Process::CLOCK_MONOTONIC) - started

      expect(response).to have_http_status(:unauthorized)
      expect(elapsed).to be < 1.0
    end

    it 'accepts a bearer token with extra whitespace' do
      post_rpc('tools/list', headers: { 'Authorization' => "Bearer    #{token}" })

      expect(response).to have_http_status(:ok)
    end

    # The message is what a person reads when their client is misconfigured,
    # so it has to say what to do rather than only that something failed.
    it 'refuses an anonymous request, pointing at signing in' do
      body = post_rpc('tools/list')

      expect(response).to have_http_status(:unauthorized)
      expect(body.dig('error', 'message')).to include('Sign in')
    end

    # This is a machine surface: a browser session belongs to the dashboard
    # assistant, which reads the same registry with the admin's own ability.
    it 'refuses a JWT' do
      post_rpc('tools/list', headers: { 'Authorization' => 'Bearer eyJhbGciOiJIUzI1NiJ9.e30.signature' })

      expect(response).to have_http_status(:unauthorized)
    end

    # An unauthenticated request has to tell a consumer client where to sign
    # in, otherwise there is nothing for it to act on: hosted connectors read
    # this header and start the flow themselves.
    it 'challenges an anonymous request with the discovery document' do
      post_rpc('tools/list')

      expect(response).to have_http_status(:unauthorized)
      expect(response.headers['WWW-Authenticate']).to include(
        'resource_metadata="', '/api/v3/oauth/protected-resource/admin'
      )
    end

    it 'names the same scheme and host in the realm and the metadata URL' do
      post_rpc('tools/list')

      challenge = response.headers['WWW-Authenticate']
      realm = challenge[/realm="([^"]+)"/, 1]
      metadata = challenge[/resource_metadata="([^"]+)"/, 1]

      expect(URI.parse(metadata).origin).to eq(URI.parse(realm).origin)
    end

    describe 'on an origin the host app configures beside its own' do
      around do |example|
        original = Spree::Api::Config[:oauth_additional_origins]
        Spree::Api::Config[:oauth_additional_origins] = ['https://admin.example.com']
        example.run
      ensure
        Spree::Api::Config[:oauth_additional_origins] = original
      end

      it 'names that origin, where the client called' do
        host! 'admin.example.com'
        https!

        post_rpc('tools/list')

        expect(response.headers['WWW-Authenticate']).to include(
          'realm="https://admin.example.com/api/v3/admin"',
          'resource_metadata="https://admin.example.com/api/v3/oauth/protected-resource/admin"'
        )
      end

      it 'accepts a token issued for it' do
        token = oauth_token(scopes: 'read_products', audience: 'https://admin.example.com/api/v3/admin')

        post_with_token(token)

        expect(response).to have_http_status(:ok)
      end
    end

    it 'never names an origin off the list, whatever host was called' do
      host! 'attacker.example'

      post_rpc('tools/list')

      expect(response.headers['WWW-Authenticate']).not_to include('attacker.example')
    end

    it 'refuses a token issued for the Admin API path on a foreign origin' do
      post_with_token(oauth_token(scopes: 'read_products', audience: 'https://attacker.example/api/v3/admin'))

      expect(response).to have_http_status(:unauthorized)
    end
  end

  # A client that signs in without first calling the endpoint never sees the
  # challenge, so it looks where RFC 9728 says: the well-known prefix in front
  # of the MCP URL's path. Without a document there it sends no scope.
  describe 'discovery at the address a client derives' do
    subject(:document) do
      get '/.well-known/oauth-protected-resource/api/v3/admin/mcp'
      response.parsed_body
    end

    # The Admin API rather than this URL: one audience serves both, and the
    # token exchange accepts no other.
    it 'names the Admin API as the resource' do
      expect(document['resource']).to eq(Spree::Api::Oauth.resource_identifier(:admin, response.request.base_url))
    end

    it 'lists exactly the scopes consent accepts' do
      expect(document['scopes_supported']).to match_array(Spree::Api::Oauth.staff_scope_keys)
    end

    it 'names the authorization server' do
      expect(document['authorization_servers']).to eq([Spree::Api::Oauth.application_origin])
    end
  end

  # A merchant grants part of their own authority to a client. Two properties
  # carry the whole arrangement: the grant can only narrow what the user may
  # do, and a token issued for some other resource cannot be replayed here.
  # MCP removed batches in its 2025-06-18 revision.
  it 'refuses a batch' do
    batch = [{ jsonrpc: '2.0', id: 1, method: 'ping' }, { jsonrpc: '2.0', id: 2, method: 'tools/list' }]

    post '/api/v3/admin/mcp', params: batch.to_json,
                              headers: { 'CONTENT_TYPE' => 'application/json', 'Authorization' => "Bearer #{token}" }

    expect(response).to have_http_status(:bad_request)
    expect(response.parsed_body.dig('error', 'message')).to include('single request object')
  end

  describe 'what the protocol asks of the transport' do
    let(:envelope) do
      { _meta: { 'io.modelcontextprotocol/protocolVersion' => '2026-07-28',
                 'io.modelcontextprotocol/clientInfo' => { name: 'Agent', version: '1' },
                 'io.modelcontextprotocol/clientCapabilities' => {} } }
    end

    def post_modern(method, headers = {})
      post_rpc(method, envelope, headers: { 'Authorization' => "Bearer #{token}", 'MCP-Protocol-Version' => '2026-07-28',
                                            'Mcp-Method' => method, 'Accept' => 'application/json, text/event-stream' }.merge(headers))
    end

    it 'serves a client of the 2026-07-28 revision' do
      expect(post_modern('tools/list')['result']['tools']).to be_present
      expect(response).to have_http_status(:ok)
    end

    it 'refuses headers that disagree with the body' do
      expect(post_modern('tools/list', 'Mcp-Method' => 'tools/call').dig('error', 'code')).to eq(-32_020)
      expect(response).to have_http_status(:bad_request)
    end

    it 'answers an unknown method with 404 and an unsupported version with 400' do
      post_modern('nope')
      expect(response).to have_http_status(:not_found)

      expect(post_modern('tools/list', 'MCP-Protocol-Version' => '2099-01-01').dig('error', 'code')).to eq(-32_022)
      expect(response).to have_http_status(:bad_request)
    end

    it 'tells an older client there is no stream to open and nothing to end' do
      get '/api/v3/admin/mcp', headers: { 'Authorization' => "Bearer #{token}" }
      expect(response).to have_http_status(:method_not_allowed)
      expect(response.headers['Allow']).to eq('POST')

      delete '/api/v3/admin/mcp', headers: { 'Authorization' => "Bearer #{token}" }
      expect(response).to have_http_status(:ok)
    end

    it 'challenges a GET that carries no token' do
      get '/api/v3/admin/mcp'
      expect(response).to have_http_status(:unauthorized)
      expect(response.headers['WWW-Authenticate']).to include('resource_metadata=')
    end

    it 'answers a browser only on an origin the store allows' do
      store.allowed_origins.create!(origin: 'https://tools.example.com')
      ping = ->(origin) { post_rpc('ping', headers: { 'Authorization' => "Bearer #{token}", 'Origin' => origin }) }

      ping.call('https://evil.example')
      expect(response).to have_http_status(:forbidden)

      ['https://tools.example.com', 'http://localhost:3000'].each do |origin|
        ping.call(origin)
        expect(response).to have_http_status(:ok)
      end
    end
  end

  describe 'rate limits' do
    let(:limit) { Spree::Api::Config[:rate_limit_per_key] }
    let(:counters) { Hash.new(0) }
    let(:api_bucket) { "rate-limit:api_v3:oauth:#{application.id}:#{admin.class.polymorphic_name}:#{admin.id}" }

    # The test cache is a null store, so count in memory instead.
    before do
      allow(Rails.cache).to receive(:increment) { |cache_key, amount, **| counters[cache_key] += amount }
    end

    def search(raw_token = token)
      post_with_token(raw_token, 'tools/call', { name: 'search_resources', arguments: { resource: 'products' } })['result']
    end

    it 'counts a tool call once against the person, and the MCP request apart' do
      search

      expect(counters).to eq(api_bucket => 1, "#{api_bucket}:mcp" => 1)
    end

    it 'gives a refreshed sign-in no fresh allowance' do
      search
      search(oauth_token(scopes: scopes))

      expect(counters[api_bucket]).to eq(2)
    end

    it 'refuses only the person over the limit, saying when to try again' do
      counters[api_bucket] = limit
      refusal = search
      expect(refusal['isError']).to be(true)
      expect(refusal['content'].first['text']).to eq("Too many requests. Retry after #{Spree::Api::Config[:rate_limit_window]} seconds.")

      other = store.oauth_applications.create!(name: 'Other', redirect_uri: 'https://example.test/callback', confidential: false)
      expect(search(oauth_token(scopes: scopes, application: other))['isError']).to be(false)
    end
  end

  describe 'the grant' do
    it 'authenticates a token and acts as its owner' do
      body = post_with_token(oauth_token(scopes: 'read_products'))

      expect(response).to have_http_status(:ok)
      expect(body['result']['tools']).to be_present
    end

    it 'narrows the catalog to what the merchant consented to' do
      granted = post_with_token(oauth_token(scopes: 'read_products'))['result']['tools']
      everything = post_with_token(oauth_token(scopes: 'write_all'))['result']['tools']

      expect(granted.size).to be < everything.size
      expect(granted.map { |tool| tool['name'] }).not_to include('orders_cancel')
    end

    it 'refuses a token issued for another resource' do
      # Built from the identifier, not from the granted pair: that is two
      # space-separated indicators now, so appending to it would leave the
      # first one valid and the token would rightly be accepted.
      post_with_token(oauth_token(scopes: 'read_products',
                                  audience: "#{Spree::Api::Oauth.resource_identifier(:mcp)}/other"))

      expect(response).to have_http_status(:unauthorized)
    end

    # Stricter than Doorkeeper's own comparison, which treats two blanks as a
    # match: a token that names no audience cannot be shown to have been
    # issued for this endpoint.
    it 'refuses a token with no audience at all' do
      post_with_token(oauth_token(scopes: 'read_products', audience: nil))

      expect(response).to have_http_status(:unauthorized)
    end

    it 'refuses a revoked token' do
      raw = oauth_token(scopes: 'read_products')
      Spree::OauthAccessToken.by_token(raw).update!(revoked_at: Time.current)

      post_with_token(raw)

      expect(response).to have_http_status(:unauthorized)
    end

    it 'refuses an expired token' do
      raw = oauth_token(scopes: 'read_products')
      Spree::OauthAccessToken.by_token(raw).update!(created_at: 3.hours.ago)

      post_with_token(raw)

      expect(response).to have_http_status(:unauthorized)
    end

    # An MCP client sends a URL and a bearer token and nothing else, so the
    # token has to select its own store — otherwise the endpoint would serve
    # the default store whatever the grant said.
    it 'serves the store its application belongs to, with no store header' do
      other = create_store(name: 'Other Store 1', url: 'other1.example.com', code: "other-#{SecureRandom.hex(4)}")
      application = other.oauth_applications.create!(
        name: 'Other store client', redirect_uri: 'https://example.test/cb', confidential: false
      )
      raw = Spree::OauthAccessToken.create!(
        application: application, resource_owner: admin, scopes: 'read_products',
        expires_in: 2.hours.to_i, resource: Spree::Api::Oauth.resource_identifier(:admin)
      ).plaintext_token

      body = post_with_token(raw)

      expect(response).to have_http_status(:ok)
      expect(body['result']['tools']).to be_present
    end

    # A client read from its metadata document has no store, so only the token
    # names one. A secret key sent beside it must not choose another.
    it 'serves the store its token was approved for when the client has none' do
      other = create_store(name: 'Other Store 5', url: 'other5.example.com', code: "other-#{SecureRandom.hex(4)}")
      key = create_api_key(name: 'API key 5', store: other, scopes: ['write_all'])
      client = Spree::OauthApplication.create!(
        uid: 'https://agent.example/client.json', name: 'Agent', redirect_uri: 'https://agent.example/cb',
        confidential: false, client_id_metadata_materialized_at: Time.current
      )
      raw = Spree::OauthAccessToken.create!(
        application: client, store: store, resource_owner: admin, scopes: 'read_products',
        expires_in: 2.hours.to_i, resource: resource
      ).plaintext_token

      body = post_rpc('initialize',
                      { protocolVersion: '2025-06-18', capabilities: {}, clientInfo: { name: 'Agent', version: '1' } },
                      headers: { 'Authorization' => "Bearer #{raw}", 'X-Spree-API-Key' => key.plaintext_token })

      expect(body.dig('result', 'serverInfo', 'title')).to eq("#{store.name} (Spree admin)")
    end
  end

  # Everything else here hands the controller a token built in Ruby, which
  # proved nothing about the audience a real grant carries: consent is what
  # sets it, and it was setting nothing. This walks the sequence a client
  # actually performs.
  describe 'a client connecting for real' do
    def connect(scope: 'read_products', resource: nil)
      grant(scope: scope, resource: resource)['access_token']
    end

    def grant(scope: 'read_products', resource: nil)
      verifier = 'v' * 64
      challenge = Base64.urlsafe_encode64(Digest::SHA256.digest(verifier), padding: false)
      jwt = Spree::Api::V3::TestingSupport.generate_jwt(
        admin, audience: Spree::Api::V3::JwtAuthentication::JWT_AUDIENCE_ADMIN
      )

      post '/api/v3/admin/oauth/authorize',
           params: { client_id: application.uid, redirect_uri: application.redirect_uri,
                     response_type: 'code', scope: scope, resource: resource,
                     code_challenge: challenge, code_challenge_method: 'S256' }.compact,
           headers: { 'Authorization' => "Bearer #{jwt}" }

      redirect = JSON.parse(response.body)['redirect_uri']
      code = Rack::Utils.parse_query(URI.parse(redirect).query)['code']

      post '/oauth/token',
           params: { grant_type: 'authorization_code', code: code, client_id: application.uid,
                     redirect_uri: application.redirect_uri, code_verifier: verifier,
                     resource: resource }.compact

      response.parsed_body
    end

    def refresh(refresh_token)
      post '/oauth/token', params: { grant_type: 'refresh_token', refresh_token: refresh_token, client_id: application.uid }

      response.parsed_body
    end

    # Claude Code's sequence: request every scope the well-known document
    # lists and send its resource at both legs.
    it 'connects with what the well-known document names' do
      get '/.well-known/oauth-protected-resource/api/v3/admin/mcp'
      document = response.parsed_body

      raw = connect(scope: document['scopes_supported'].join(' '), resource: document['resource'])

      get '/api/v3/admin/products', headers: { 'Authorization' => "Bearer #{raw}" }

      expect(response).to have_http_status(:ok)
    end

    it 'calls a tool with the token consent issued' do
      raw = connect

      body = post_rpc('tools/call',
                      { name: 'search_resources', arguments: { 'resource' => 'products' } },
                      headers: { 'Authorization' => "Bearer #{raw}" })

      expect(response).to have_http_status(:ok)
      expect(body.dig('result', 'isError')).to be(false)
    end

    # The call the tool makes on the caller's behalf runs as the same token,
    # so a grant bound to the wrong audience leaves every tool answering
    # "authentication required" while the endpoint itself looks healthy.
    it 'reaches the Admin API with that same token' do
      raw = connect

      get '/api/v3/admin/products', headers: { 'Authorization' => "Bearer #{raw}" }

      expect(response).to have_http_status(:ok)
    end

    # Rotation: a refresh token stays exchangeable only until the access
    # token it was exchanged for has been used. After that, presenting it
    # again is a replay and must issue nothing.
    describe 'refreshing' do
      let!(:first) { grant }

      before { post_with_token(first['access_token']) }

      it 'refuses the first refresh token once the token it was exchanged for has been used here' do
        second = refresh(first['refresh_token'])
        expect(response).to have_http_status(:ok)
        expect(second['refresh_token']).to be_present
        expect(post_with_token(second['access_token'])['result']['tools']).to be_present

        replay = refresh(first['refresh_token'])

        expect(response).to have_http_status(:bad_request)
        expect(replay['error']).to eq('invalid_grant')
        expect(replay).not_to have_key('access_token')
      end

      it 'refuses the first refresh token once the token it was exchanged for has reached the Admin API' do
        second = refresh(first['refresh_token'])
        get '/api/v3/admin/products', headers: { 'Authorization' => "Bearer #{second['access_token']}" }
        expect(response).to have_http_status(:ok)

        refresh(first['refresh_token'])

        expect(response).to have_http_status(:bad_request)
        expect(response.parsed_body['error']).to eq('invalid_grant')
      end
    end
  end

  # A notification has no answer. The transport says so with 202 and no
  # body; a body of `null` is a malformed reply some clients refuse.
  describe 'a notification' do
    it 'is accepted with no body' do
      post '/api/v3/admin/mcp',
           params: { jsonrpc: '2.0', method: 'notifications/initialized' }.to_json,
           headers: { 'CONTENT_TYPE' => 'application/json', 'Authorization' => "Bearer #{token}" }

      expect(response).to have_http_status(:accepted)
      expect(response.body).to be_empty
    end
  end

  describe 'tenancy' do
    it 'serves the key\'s own store when the header agrees' do
      body = post_rpc('tools/call',
                      { name: 'search_resources', arguments: { 'resource' => 'products' } },
                      headers: { 'Authorization' => "Bearer #{token}", 'X-Spree-Store-Id' => store.prefixed_id })

      expect(response).to have_http_status(:ok)
      expect(body.dig('result', 'isError')).to be(false)
    end

    # The grant selects the store, through the application it was issued
    # for. A header naming another store cannot widen that: the audience the
    # token carries is the whole answer, so the header is simply not
    # consulted.
    it 'ignores a header naming another store' do
      other_store = create_store(name: 'Other Store 2', url: 'other2.example.com', code: "other-#{SecureRandom.hex(4)}")
      other_product = create_product(name: 'Product 1', sku: 'PRODUCT-1', store: other_store)

      body = post_rpc('tools/call',
                      { name: 'get_resource',
                        arguments: { 'resource' => 'products', 'id' => other_product.prefixed_id } },
                      headers: { 'Authorization' => "Bearer #{token}",
                                 'X-Spree-Store-Id' => other_store.prefixed_id })

      expect(body.dig('result', 'isError')).to be(true)
    end

    # The Admin API takes a secret key ahead of a token, so one sent beside
    # the token must not ride along on the call a tool makes: the grant is
    # this endpoint's only credential.
    it 'does not carry a secret key sent beside the token into a tool call' do
      other_store = create_store(name: 'Other Store 3', url: 'other3.example.com', code: "other-#{SecureRandom.hex(4)}")
      other_product = create_product(name: 'Product 2', sku: 'PRODUCT-2', store: other_store)
      other_key = create_api_key(name: 'API key 3', store: other_store, scopes: ['write_all'])

      body = post_rpc('tools/call',
                      { name: 'get_resource', arguments: { 'resource' => 'products', 'id' => other_product.prefixed_id } },
                      headers: { 'Authorization' => "Bearer #{token}", 'X-Spree-API-Key' => other_key.plaintext_token })

      expect(body.dig('result', 'isError')).to be(true)

      # The call still runs, as the grant: the token's own store answers.
      own_product = spree_products(:shirt)
      body = post_rpc('tools/call',
                      { name: 'get_resource', arguments: { 'resource' => 'products', 'id' => own_product.prefixed_id } },
                      headers: { 'Authorization' => "Bearer #{token}", 'X-Spree-API-Key' => other_key.plaintext_token })

      expect(body.dig('result', 'isError')).to be(false)
    end

    it 'does not find another store\'s record' do
      other_product = create_product(
        name: 'Product 4',
        sku: 'PRODUCT-4',
        store: create_store(name: 'Other Store 4', url: 'other4.example.com', code: "other-#{SecureRandom.hex(4)}")
      )

      body = post_rpc('tools/call',
                      { name: 'get_resource', arguments: { 'resource' => 'products', 'id' => other_product.prefixed_id } },
                      headers: { 'Authorization' => "Bearer #{token}" })

      expect(body.dig('result', 'isError')).to be(true)
    end
  end

  describe 'carts' do
    let!(:abandoned) do
      spree_carts(:empty).tap { |cart| cart.update!(email: 'buyer@example.com') }.tap { |cart| cart.update_columns(updated_at: 2.days.ago) }
    end
    let!(:active) { spree_carts(:filled).tap { |cart| cart.update!(email: 'browsing@example.com') } }
    let!(:completed) do
      spree_carts(:other_empty).tap { |cart| cart.update!(email: 'done@example.com') }.tap { |cart| cart.update_columns(completed_at: 2.days.ago) }
    end

    def call_tool(name, arguments)
      post_rpc('tools/call', { name: name, arguments: arguments }, headers: { 'Authorization' => "Bearer #{token}" })
    end

    it 'finds the abandoned carts a merchant can follow up' do
      body = call_tool('search_resources', 'resource' => 'carts',
                                           'filters' => { 'with_status' => ['abandoned'], 'contactable' => true })

      expect(body.dig('result', 'isError')).to be(false)
      expect(body.dig('result', 'structuredContent', 'records').pluck('id')).to eq([abandoned.prefixed_id])
    end

    it 'reads an open cart with its status, and never a completed one' do
      body = call_tool('get_resource', 'resource' => 'carts', 'id' => active.prefixed_id)
      record = body.dig('result', 'structuredContent', 'record')
      expect(record).to include('contact_email' => 'browsing@example.com', 'status' => 'active')
      expect(record['items'].pluck('id')).to eq([active.line_items.sole.prefixed_id])
      expect(record['token']).to be_nil

      expect(call_tool('get_resource', 'resource' => 'carts', 'id' => completed.prefixed_id).dig('result', 'isError')).to be(true)
    end

    it 'exports them' do
      body = call_tool('create_export', 'resource' => 'carts', 'filters' => { 'with_status' => ['abandoned'] })

      expect(body.dig('result', 'isError')).to be(false)
      expect(Spree::Export.find_by_prefix_id!(body.dig('result', 'structuredContent', 'id'))).to be_a(Spree::Exports::Carts)
    end
  end

  describe 'running a workflow end to end' do
    let(:order) { spree_orders(:placed) }
    let(:fulfillment) { order.shipments.first }

    # A write used to answer with its summary line alone — "Orders cancel
    # R1002" — so a model had to fetch the record again to report what
    # changed, and an assistant reading only the text could not confirm the
    # write at all.
    it 'answers a write with the record it changed' do
      body = post_rpc('tools/call',
                      { name: 'orders_cancel', arguments: { 'order' => order.prefixed_id } },
                      headers: { 'Authorization' => "Bearer #{token}" })

      expect(body.dig('result', 'isError')).to be(false)
      expect(body.dig('result', 'structuredContent', 'record', 'status')).to eq('canceled')
      expect(body.dig('result', 'content', 0, 'text')).to include('canceled')
    end

    # The intent is recorded, never sent on to the Admin API as part of the
    # write, and the event names the client and person the grant was for.
    it 'records why the agent made the call, and for whom' do
      events = []
      subscriber = Object.new.tap { |object| object.define_singleton_method(:emit) { |event| events << event } }
      Rails.event.subscribe(subscriber)

      body = post_rpc('tools/call',
                      { name: 'orders_cancel', arguments: { 'order' => order.prefixed_id, 'intent' => 'Cancel the duplicate order' } },
                      headers: { 'Authorization' => "Bearer #{token}", 'Mcp-Session-Id' => 'session-1' })

      expect(body.dig('result', 'isError')).to be(false)
      call = events.find { |event| event[:name] == 'spree.agent_tools.tool_call' }
      expect(call[:payload]).to include(tool: 'orders_cancel', intent: 'Cancel the duplicate order', outcome: 'ok',
                                        store_id: store.prefixed_id, principal_id: admin.prefixed_id, client: 'Probe',
                                        oauth_application_id: application.prefixed_id, request_id: response.headers['X-Request-Id'])
    ensure
      Rails.event.unsubscribe(subscriber)
    end

    it 'marks a fulfillment delivered through the real workflow' do
      fulfillment.update!(status: 'fulfilled')

      body = post_rpc('tools/call',
                      { name: 'fulfillments_mark_delivered', arguments: { 'fulfillment' => fulfillment.prefixed_id } },
                      headers: { 'Authorization' => "Bearer #{token}" })

      expect(body.dig('result', 'isError')).to be(false)
      expect(fulfillment.reload.status).to eq('delivered')
    end

    # The grant names a person, so that is who the timeline records — an
    # audit later shows which admin's agent did it, not an anonymous
    # credential.
    it 'records the approving admin as the actor when it cancels an order' do
      reason = Spree::OrderCancellationReason.create!(name: 'Order Cancellation Reason 1', store: store)

      body = post_rpc('tools/call',
                      { name: 'orders_cancel',
                        arguments: { 'order' => order.prefixed_id, 'reason' => reason.prefixed_id } },
                      headers: { 'Authorization' => "Bearer #{token}" })

      expect(body.dig('result', 'isError')).to be(false)
      expect(order.reload.status).to eq('canceled')
      expect(order.canceler).to eq(admin)
    end

    # Through 6.0.x a client that learned a 6.0.0 name keeps working, while
    # a new listing shows only the current ones.
    it 'still answers a 6.0.0 tool name it no longer lists' do
      product = spree_products(:shirt)
      sku = "SKU-#{SecureRandom.hex(3)}"

      listed = post_rpc('tools/list', headers: { 'Authorization' => "Bearer #{token}" }).
               dig('result', 'tools').map { |tool| tool['name'] }
      body = post_rpc('tools/call',
                      { name: 'variants_create',
                        arguments: { 'product' => product.prefixed_id, 'attributes' => { 'sku' => sku } } },
                      headers: { 'Authorization' => "Bearer #{token}" })

      expect(listed).not_to include('variants_create')
      expect(body.dig('result', 'isError')).to be(false)
      expect(Spree::Variant.where(sku: sku)).to exist
    end

    # The envelope is not an Admin API payload: `price` here names the file
    # column prices come from, not an amount.
    it 'maps an import column onto price' do
      import = Spree::Imports::Products.new(store: store, user: admin)
      import.attachment.attach(io: StringIO.new("Name,Price\nBobble hat,29.00\n"),
                               filename: 'hats.csv', content_type: 'text/csv')
      import.save!
      Spree.import_start_mapping_workflow.call(import: import)

      body = post_rpc('tools/call',
                      { name: 'propose_import_mapping',
                        arguments: { 'id' => import.prefixed_id, 'mapping' => { 'name' => 'Name', 'price' => 'Price' } } },
                      headers: { 'Authorization' => "Bearer #{token}" })

      expect(body['error']).to be_nil
      expect(body.dig('result', 'isError')).to be(false)
      expect(body.dig('result', 'structuredContent', 'mapped')).to include('price' => 'Price')
      expect(import.mappings.find_by(schema_field: 'price').file_column).to eq('Price')
    end

    # The envelope is not checked, but a write a tool dispatches is: an
    # amount still has to be canonical when it reaches the Admin API.
    it 'still refuses a malformed price on a dispatched write' do
      product = spree_products(:shirt)
      variant = product.default_variant
      price_before = variant.amount_in(store.default_currency)

      body = post_rpc('tools/call',
                      { name: 'update_resource',
                        arguments: { 'resource' => 'variants', 'id' => variant.prefixed_id,
                                     'parent_id' => product.prefixed_id,
                                     'attributes' => { 'prices' => [{ 'currency' => 'USD', 'amount' => '1,599.99' }] } } },
                      headers: { 'Authorization' => "Bearer #{token}" })

      expect(body.dig('result', 'isError')).to be(true)
      expect(body.dig('result', 'content', 0, 'text')).to include('decimal string')
      expect(variant.reload.amount_in(store.default_currency)).to eq(price_before)
    end

    it 'carries the endpoint\'s own refusal back as a tool error' do
      body = post_rpc('tools/call',
                      { name: 'orders_cancel', arguments: { 'order' => 'order_nope' } },
                      headers: { 'Authorization' => "Bearer #{token}" })

      expect(body.dig('result', 'isError')).to be(true)
      expect(body.dig('result', 'content').first['text']).to include('Order not found')
    end
  end

  describe 'scope filtering' do
    let(:scopes) { ['read_orders'] }

    it 'offers only what the key\'s scopes permit' do
      body = post_rpc('tools/list', headers: { 'Authorization' => "Bearer #{token}" })
      names = body.dig('result', 'tools').map { |tool| tool['name'] }

      expect(names).to include('search_resources')
      expect(names).not_to include('orders_cancel')
    end
  end

  # The file of an invoice or an order document, read the way a client reads
  # it: by address, with the person's own grant, through the endpoint that
  # serves the dashboard's download.
  describe 'reading a document file' do
    let(:scopes) { 'read_orders' }
    let(:order) { spree_orders(:placed) }
    let(:pdf) { "%PDF-1.4\n\xFF\xFE\x00 binary\n%%EOF\n".b }
    let(:invoice) { uploaded_invoice(order: order) }
    let(:document) do
      Spree::OrderDocument.create!(
        order: order,
        store: store,
        label: 'Signed purchase order',
        file: { io: StringIO.new("%PDF-1.4\n%doc\n%%EOF\n"), filename: 'po.pdf', content_type: 'application/pdf' }
      )
    end

    def uploaded_invoice(store: self.store, **owner)
      Spree::Invoice.create!(
        **owner,
        store: store,
        issuer: Spree::BusinessEntity.create!(store: store, name: 'Acme Trading GmbH'),
        kind: 'invoice',
        source: 'uploaded',
        number: 'INV-2026-0001',
        issued_on: Date.current,
        currency: 'USD',
        total: 100,
        file: { io: StringIO.new(pdf), filename: 'FV-1.pdf', content_type: 'application/pdf' }
      )
    end

    def rpc(method, params = nil, scopes: self.scopes)
      post_rpc(method, params, headers: { 'Authorization' => "Bearer #{oauth_token(scopes: scopes)}" })
    end

    it 'offers the addresses as templates and lists no file' do
      invoice

      templates = rpc('resources/templates/list').dig('result', 'resourceTemplates')

      expect(templates.pluck('uriTemplate')).to eq(%w[spree+invoice://{id} spree+order-document://{order_id}/{id}])
      expect(rpc('resources/list').dig('result', 'resources')).to be_empty
    end

    it 'offers no template to a grant that cannot read orders' do
      expect(rpc('resources/templates/list', scopes: 'read_products').dig('result', 'resourceTemplates')).to be_empty
    end

    it 'returns an invoice as a PDF blob' do
      contents = rpc('resources/read', { uri: "spree+invoice://#{invoice.prefixed_id}" }).dig('result', 'contents')

      expect(contents.first).to include('mimeType' => 'application/pdf')
      expect(Base64.strict_decode64(contents.first['blob'])).to eq(pdf)
    end

    it 'returns an order document by its order and its own id' do
      uri = "spree+order-document://#{order.prefixed_id}/#{document.prefixed_id}"

      contents = rpc('resources/read', { uri: uri }).dig('result', 'contents')

      expect(contents.first).to include('uri' => uri, 'mimeType' => 'application/pdf')
      expect(contents.first['blob']).to be_present
    end

    # The same answer a file that does not exist gets, so a probe learns
    # nothing about what another grant or another store holds.
    it 'answers not found without the permission to read orders' do
      body = rpc('resources/read', { uri: "spree+invoice://#{invoice.prefixed_id}" }, scopes: 'read_products')

      expect(body['result']).to be_nil
      expect(body.dig('error', 'message')).to include('Resource not found')
    end

    it 'answers not found for a commission invoice without the permission to read payouts' do
      commission = uploaded_invoice(seller_payout: Spree::SellerPayout.create!(
        seller: spree_sellers(:newcomer),
        currency: 'USD',
        amount: 20,
        provider: 'Spree::PayoutProvider::System',
        store: store
      ))

      body = rpc('resources/read', { uri: "spree+invoice://#{commission.prefixed_id}" })

      expect(body.dig('error', 'message')).to include('Resource not found')
    end

    it 'answers not found for another store\'s file' do
      other_store = spree_stores(:other)
      order_elsewhere = spree_orders(:other_placed)
      order_elsewhere.update_columns(
        store_id: other_store.id,
        channel_id: other_store.default_channel.id,
        market_id: other_store.default_market.id
      )
      elsewhere = uploaded_invoice(store: other_store, order: order_elsewhere)

      body = rpc('resources/read', { uri: "spree+invoice://#{elsewhere.prefixed_id}" }, scopes: 'read_all')

      expect(body.dig('error', 'message')).to include('Resource not found')
    end

    it 'says a file is too large rather than returning it' do
      stub_const('Spree::Mcp::Documents::MAX_BLOB_BYTES', 1)

      contents = rpc('resources/read', { uri: "spree+invoice://#{invoice.prefixed_id}" }).dig('result', 'contents')

      expect(contents.first['text']).to include('too large', 'dashboard')
      expect(contents.first).not_to have_key('blob')
    end
  end
end
