require 'spec_helper'

# The shopper's endpoint, from the header down: the storefront's server-side
# key it takes, the credentials it refuses, the tools it offers and what a
# call returns. Every request is what the storefront's /mcp forward sends.
RSpec.describe 'Store MCP endpoint', type: :request do
  let(:store) { @default_store }
  let(:api_key) { create(:api_key, :server_side, store: store) }
  let(:agent_ip) { '203.0.113.7' }
  let(:key_headers) { { 'X-Spree-Api-Key' => api_key.token, 'X-Spree-Buyer-IP' => agent_ip } }

  let!(:product) { create(:product, store: store, status: 'active', name: 'Linen Shirt', cost_price: 7) }
  let!(:draft_product) { create(:product, store: store, status: 'draft', name: 'Linen Draft') }

  def post_rpc(method, params = nil, headers: key_headers, path: '/api/v3/store/mcp')
    message = { jsonrpc: '2.0', id: 1, method: method }
    message[:params] = params if params

    post path, params: message.to_json, headers: { 'CONTENT_TYPE' => 'application/json' }.merge(headers)
    response.parsed_body
  end

  def call_tool(name, arguments = {})
    post_rpc('tools/call', { name: name, arguments: arguments })['result']
  end

  # A UCP tool's answer: a normal result, refusals included.
  def ucp(name, catalog, headers: key_headers)
    post_rpc('tools/call', { name: name, arguments: { meta: { 'ucp-agent' => { profile: 'https://agent.example/profile' } },
                                                      catalog: catalog } }, headers: headers).dig('result', 'structuredContent')
  end

  describe 'initialize' do
    it 'names the store server and tells the model where to start' do
      result = post_rpc('initialize', { protocolVersion: '2025-06-18', capabilities: {},
                                        clientInfo: { name: 'rspec', version: '1' } })['result']

      expect(result.dig('serverInfo', 'name')).to eq('spree-store')
      expect(result['instructions']).to include('search_catalog')
      expect(result['instructions']).not_to include('send_feedback')
    end
  end

  it 'answers a notification with 202 and no body, as the transport requires' do
    post '/api/v3/store/mcp', params: { jsonrpc: '2.0', method: 'notifications/initialized' }.to_json,
                              headers: key_headers.merge('CONTENT_TYPE' => 'application/json')

    expect(response).to have_http_status(:accepted)
    expect(response.body).to be_empty
  end

  # The admin server serves export, invoice and order document files. This
  # one is reached with a public key, so it offers none and reads none.
  describe 'files' do
    let(:invoice) do
      order = create(:completed_order_with_totals, store: store)
      create(:invoice, order: order, file: { io: StringIO.new('%PDF-1.4'), filename: 'FV-1.pdf', content_type: 'application/pdf' })
    end

    it 'lists no files and no file addresses' do
      expect(post_rpc('resources/list').dig('result', 'resources')).to be_empty
      expect(post_rpc('resources/templates/list').dig('result', 'resourceTemplates')).to be_empty
    end

    it 'does not read an invoice by its address' do
      body = post_rpc('resources/read', { uri: "spree+invoice://#{invoice.prefixed_id}" })

      expect(body.dig('result', 'contents')).to be_blank
      expect(body.to_json).not_to include('FV-1.pdf', Base64.strict_encode64('%PDF-1.4'))
    end
  end

  describe 'tools/list' do
    let(:tools) { post_rpc('tools/list').dig('result', 'tools') }

    it 'offers the storefront catalog and nothing else' do
      expected = Spree::AgentTools::DefaultCatalog::STOREFRONT_TOOLS.map { |name| name.constantize.tool_name }

      expect(tools.pluck('name')).to match_array(expected)
    end

    it 'offers no admin tool, generic or built from an operation' do
      names = tools.pluck('name')

      expect(names).not_to include('search_resources', 'get_resource', 'describe_resource', 'orders_cancel')
    end

    it 'marks every tool read-only' do
      expect(tools.map { |tool| tool.dig('annotations', 'readOnlyHint') }).to all(be(true))
    end
  end

  describe 'tools/call' do
    it 'finds an active product and leaves a draft out' do
      answer = ucp('search_catalog', { query: 'Linen' })

      expect(answer['products'].pluck('id')).to eq([product.prefixed_id])
      expect(answer.dig('ucp', 'capabilities')).to have_key('dev.ucp.shopping.catalog.search')
    end

    it 'gives each product the link to its page on the storefront' do
      store.update!(preferred_storefront_url: 'https://shop.example.com')

      expect(ucp('search_catalog', { query: 'Linen' }).dig('products', 0, 'url')).
        to eq("https://shop.example.com/products/#{product.slug}")
    end

    it 'reads a product through the Store serializer, without back-office fields' do
      result = call_tool('get_product', { catalog: { id: product.slug } })

      expect(result.dig('structuredContent', 'product', 'id')).to eq(product.prefixed_id)
      expect(result.dig('structuredContent', 'product', 'variants')).to be_present
      expect(result['content'].first['text']).not_to include('cost_price')
    end

    it 'cannot read a draft product, and says so in a message' do
      answer = ucp('get_product', { id: draft_product.prefixed_id })

      expect(answer.dig('ucp', 'status')).to eq('error')
      expect(answer.dig('messages', 0, 'code')).to eq('not_found')
    end

    it 'offers no feedback tool' do
      expect(post_rpc('tools/list').dig('result', 'tools').pluck('name')).not_to include('send_feedback')
    end

    # Resolved as for any Store API request from the storefront: the key's
    # binding, else the channel header, else the default.
    describe 'the channel' do
      let(:wholesale) { create(:channel, store: store, code: 'wholesale') }
      let!(:wholesale_only) do
        create(:product, store: store, status: 'active', name: 'Wool Scarf').tap do |scarf|
          scarf.product_publications.destroy_all
          create(:product_publication, product: scarf, channel: wholesale)
        end
      end

      it 'is the default channel when the storefront names none' do
        expect(ucp('get_product', { id: product.slug })['product']).to be_present
        expect(ucp('get_product', { id: wholesale_only.slug }).dig('messages', 0, 'code')).to eq('not_found')
      end

      it 'is the one the storefront names in X-Spree-Channel, by code or id' do
        expect(ucp('get_product', { id: wholesale_only.slug },
                   headers: key_headers.merge('X-Spree-Channel' => 'wholesale'))['product']).to be_present
        expect(ucp('get_product', { id: wholesale_only.slug },
                   headers: key_headers.merge('X-Spree-Channel' => wholesale.prefixed_id))['product']).to be_present
      end

      it 'is the key\'s own when it is bound to one' do
        bound_key = create(:api_key, :server_side, store: store, channel: wholesale)
        headers = key_headers.merge('X-Spree-Api-Key' => bound_key.token)

        expect(ucp('get_product', { id: wholesale_only.slug }, headers: headers)['product']).to be_present
        expect(ucp('get_product', { id: product.slug }, headers: headers).dig('messages', 0, 'code')).to eq('not_found')
      end

      it 'refuses a header that names another channel than the key\'s, as the Store API does' do
        bound_key = create(:api_key, :server_side, store: store, channel: wholesale)

        post_rpc('tools/list', headers: key_headers.merge('X-Spree-Api-Key' => bound_key.token,
                                                          'X-Spree-Channel' => store.default_channel.prefixed_id))

        expect(response).to have_http_status(:unprocessable_content)
      end
    end

    it 'does not run an admin tool by name' do
      body = post_rpc('tools/call', { name: 'search_resources', arguments: { resource: 'products' } })

      expect(body['result']).to be_nil
      expect(body.dig('error', 'data')).to include('search_resources')
    end

    # The endpoint counts the agent's request against a limit of its own, per
    # key and caller address. The Store API calls a tool makes for it are not
    # counted again, so one shopper's search does not cost several units.
    describe 'the rate limit' do
      def counted_scopes
        scopes = []
        allow(Rails.cache).to receive(:increment).and_wrap_original do |original, key, *rest, **options|
          scopes << key if key.to_s.start_with?('rate-limit:')
          original.call(key, *rest, **options)
        end
        yield
        scopes
      end

      it 'counts the request once, in its own bucket, and no dispatched call' do
        keys = counted_scopes { ucp('search_catalog', { query: 'Linen' }) }

        expect(keys).to eq(["rate-limit:store_mcp:#{api_key.token}:#{agent_ip}"])
      end

      it 'refuses a request over the limit' do
        allow(Rails.cache).to receive(:increment).and_call_original
        allow(Rails.cache).to receive(:increment).with(start_with('rate-limit:store_mcp:'), any_args).
          and_return(Spree::Api::Config[:rate_limit_store_mcp] + 1)

        post_rpc('tools/list')

        expect(response).to have_http_status(:too_many_requests)
        expect(response.headers['X-RateLimit-Limit']).to eq(Spree::Api::Config[:rate_limit_store_mcp].to_s)
      end

      # The storefront reports each agent's address, so one agent cannot use
      # up every other agent's requests.
      it 'counts each agent the storefront names in X-Spree-Buyer-IP apart' do
        keys = counted_scopes do
          post_rpc('tools/list')
          post_rpc('tools/list', headers: key_headers.merge('X-Spree-Buyer-IP' => '198.51.100.7'))
        end

        expect(keys).to eq(["rate-limit:store_mcp:#{api_key.token}:#{agent_ip}",
                            "rate-limit:store_mcp:#{api_key.token}:198.51.100.7"])
      end

      it 'refuses an X-Spree-Buyer-IP that is not one address, as the Store API does' do
        post_rpc('tools/list', headers: key_headers.merge('X-Spree-Buyer-IP' => '198.51.100.7, 10.0.0.1'))

        expect(response).to have_http_status(:bad_request)
      end

      # Set in the Rack environment, which a request from outside cannot
      # reach: its headers arrive as HTTP_*.
      it 'cannot be skipped by a header' do
        keys = counted_scopes do
          get '/api/v3/store/store', headers: key_headers.merge('spree.rate_limit.counted' => 'true')
        end

        expect(keys).to eq(["rate-limit:api_v3:#{api_key.token}:#{agent_ip}"])
      end
    end

    # A dispatched call carries the key, the host, the channel the storefront
    # named and the agent's address, and nothing else the caller sent: no
    # cart token, no cookie, no proxy header.
    it 'forwards none of the caller\'s other headers' do
      dispatched = []
      allow(Rails.application).to receive(:call).and_wrap_original do |original, env|
        dispatched << env.dup if env['PATH_INFO'] == '/api/v3/store/store'
        original.call(env)
      end

      post '/api/v3/store/mcp',
           params: { jsonrpc: '2.0', id: 1, method: 'tools/call', params: { name: 'get_store', arguments: {} } }.to_json,
           headers: key_headers.merge('CONTENT_TYPE' => 'application/json', 'X-Spree-Token' => 'cart-token',
                                      'Cookie' => 'session=1', 'X-Forwarded-For' => '198.51.100.9',
                                      'X-Spree-Channel' => store.default_channel.prefixed_id)

      expect(dispatched.size).to eq(1)
      headers = dispatched.first.keys.grep(/\AHTTP_/)
      expect(headers).to contain_exactly('HTTP_X_SPREE_API_KEY', 'HTTP_HOST', 'HTTP_ACCEPT', 'HTTP_X_SPREE_CHANNEL',
                                         'HTTP_X_SPREE_BUYER_IP')
      expect(dispatched.first['HTTP_X_SPREE_CHANNEL']).to eq(store.default_channel.prefixed_id)
      expect(dispatched.first['HTTP_X_SPREE_BUYER_IP']).to eq(agent_ip)
      expect(dispatched.first['REMOTE_ADDR']).to eq(agent_ip)
      expect(dispatched.first['REQUEST_METHOD']).to eq('GET')
    end

    # The Store API's key-wide caps, such as those on discount code guesses,
    # run only for a request that names its caller in X-Spree-Buyer-IP.
    it 'names the agent in X-Spree-Buyer-IP on each dispatched call' do
      buyer_ips = []
      allow_any_instance_of(Spree::Api::V3::Store::StoreController).to(
        receive(:buyer_ip).and_wrap_original { |original| original.call.tap { |ip| buyer_ips << ip } }
      )

      call_tool('get_store')

      expect(buyer_ips.uniq).to eq([agent_ip])
    end

    # An app that forces SSL would redirect a plain-http call to https, and
    # the tool would answer nothing.
    it 'makes each call on the scheme the request arrived on' do
      schemes = []
      allow(Rails.application).to receive(:call).and_wrap_original do |original, env|
        schemes << [env['rack.url_scheme'], env['HTTPS']] if env['PATH_INFO'] == '/api/v3/store/store'
        original.call(env)
      end

      https!
      call_tool('get_store')

      expect(schemes).to eq([%w[https on]])
    end

    # The input schema already refuses it, before the tool runs.
    it 'reports a catalog of the wrong shape to the model' do
      result = call_tool('search_catalog', { catalog: 'cheap' })

      expect(result['isError']).to be(true)
      expect(result['content'].first['text']).to include('catalog')
    end

    context 'with a tool an extension registers on the back office' do
      let(:extension_tool) do
        Class.new(Spree::AgentTool) do
          tool_name 'extension_admin_probe'
          description 'An admin tool with no permission of its own.'

          def call = { secret: 'admin only' }
        end
      end

      before do
        stub_const('ExtensionAdminProbe', extension_tool)
        Spree.admin_agent_tools << 'ExtensionAdminProbe'
      end

      after { Spree.admin_agent_tools.instance_variable_get(:@tool_names).delete('ExtensionAdminProbe') }

      it 'neither lists nor runs it' do
        expect(post_rpc('tools/list').dig('result', 'tools').pluck('name')).not_to include('extension_admin_probe')

        body = post_rpc('tools/call', { name: 'extension_admin_probe', arguments: {} })
        expect(body['result']).to be_nil
        expect(response.body).not_to include('admin only')
      end

      it 'cannot be filed on the storefront registry' do
        expect { Spree.store_agent_tools << extension_tool }.to raise_error(ArgumentError, /admin surface/)
      end

      # Registered by name, the class is not checked until it is used, so
      # the registry refuses it there.
      it 'is not offered even when filed on the storefront registry by name' do
        Spree.store_agent_tools << 'ExtensionAdminProbe'

        expect(post_rpc('tools/list').dig('result', 'tools').pluck('name')).not_to include('extension_admin_probe')
        expect(post_rpc('tools/call', { name: 'extension_admin_probe', arguments: {} })['result']).to be_nil
      ensure
        Spree.store_agent_tools.instance_variable_get(:@tool_names).delete('ExtensionAdminProbe')
      end
    end
  end

  # Recorded like an admin call, so the people running the store see what
  # agents do. A stuck shopper's agent is never reported to the merchant.
  describe 'recording' do
    it 'records each tool call' do
      events = []
      allow(Rails.event).to receive(:notify).and_wrap_original do |original, name, payload = {}, **rest|
        events << [name, payload] if name == 'spree.agent_tools.tool_call'
        original.call(name, payload, **rest)
      end

      ucp('search_catalog', { query: 'Linen' })

      expect(events.size).to eq(1)
      expect(events.first.last).to include(tool: 'search_catalog', outcome: 'ok', surface: 'mcp', store_id: store.prefixed_id)
    end

    # A session id the caller picks would start a new record on every request.
    it 'tells conversations apart by the caller\'s address only' do
      conversations = []
      allow(Spree::AgentTools::CallLog).to receive(:new).and_wrap_original do |original, *args, **options|
        conversations << options[:conversation]
        original.call(*args, **options)
      end

      post_rpc('tools/list', headers: key_headers.merge('Mcp-Session-Id' => SecureRandom.hex))

      expect(response).to have_http_status(:ok)
      expect(conversations).to eq(["ip:#{agent_ip}"])
    end

    it 'sends no stuck report, to the merchant or the error tracker' do
      allow(Rails.cache).to receive(:increment).and_call_original
      allow(Rails.cache).to receive(:increment).with(end_with('/count'), any_args).and_return(Spree::AgentTools::CallLog::STUCK_AFTER)
      allow(Spree::AgentTools::FeedbackReport).to receive(:deliver_later)
      allow(Rails.error).to receive(:report).and_call_original

      post_rpc('tools/call', { name: 'search_catalog', arguments: { catalog: { query: 'x', filters: { price: { min: 'cheap' } } } } })
      post_rpc('tools/call', { name: 'nothing_here', arguments: {} })

      expect(Spree::AgentTools::FeedbackReport).not_to have_received(:deliver_later)
      expect(Rails.error).not_to have_received(:report).with(kind_of(Spree::AgentTools::AgentStuck), any_args)
    end
  end

  # MCP dropped JSON-RPC batching in its 2025-06-18 revision. Here a batch
  # would let one rate-limited request carry any number of messages.
  describe 'a batch' do
    let(:batch) { Array.new(3) { |i| { jsonrpc: '2.0', id: i, method: 'tools/call', params: { name: 'get_store', arguments: {} } } } }

    it 'is refused before any message is handled' do
      dispatched = []
      allow(Rails.application).to receive(:call).and_wrap_original do |original, env|
        dispatched << env['PATH_INFO'] unless env['PATH_INFO'] == '/api/v3/store/mcp'
        original.call(env)
      end
      expect(Spree::Mcp::Server).not_to receive(:for)

      post '/api/v3/store/mcp', params: "  \n#{batch.to_json}", headers: key_headers.merge('CONTENT_TYPE' => 'application/json')

      expect(response).to have_http_status(:bad_request)
      expect(response.parsed_body).to eq(
        'jsonrpc' => '2.0', 'id' => nil,
        'error' => { 'code' => -32_600,
                     'message' => 'Batches are not supported on this endpoint. Send one JSON-RPC request at a time.' }
      )
      expect(dispatched).to be_empty
    end

    it 'leaves a single request alone' do
      expect(call_tool('get_store')['isError']).to be(false)
    end
  end

  # The Store API's body limit (Spree::Api::Config[:max_request_body_size])
  # covers this endpoint like every other one under /api/v3.
  it 'refuses a body over the Store API limit before reading it' do
    expect(Spree::Mcp::Server).not_to receive(:for)
    padding = 'x' * (Spree::Api::Config[:max_request_body_size] + 1)

    post '/api/v3/store/mcp', params: { jsonrpc: '2.0', id: 1, method: 'ping', padding: padding }.to_json,
                              headers: key_headers.merge('CONTENT_TYPE' => 'application/json')

    expect(response).to have_http_status(:payload_too_large)
    expect(response.parsed_body).to eq('error' => { 'code' => 'request_too_large', 'message' => 'Request body too large' })
  end

  # The API's size limit (`RequestSizeLimit`) measures every body itself, so
  # the endpoint never sees one over the limit, stated or not.
  describe 'a body sent without a usable length' do
    let(:limit) { Spree::Api::Config[:max_request_body_size] }

    def ping_of(size)
      message = { jsonrpc: '2.0', id: 1, method: 'ping', params: { _meta: { pad: '' } } }
      message[:params][:_meta][:pad] = 'x' * (size - message.to_json.bytesize)
      message.to_json
    end

    def post_chunked(body)
      post '/api/v3/store/mcp', params: body, headers: key_headers.merge('CONTENT_TYPE' => 'application/json'),
                                env: { 'HTTP_TRANSFER_ENCODING' => 'chunked', 'CONTENT_LENGTH' => '10' }
    end

    it 'is refused before the endpoint runs when it is over the limit' do
      expect_any_instance_of(Spree::Api::V3::Store::McpController).not_to receive(:create)

      post_chunked(ping_of(limit + 1))

      expect(response).to have_http_status(:payload_too_large)
      expect(response.parsed_body).to eq('error' => { 'code' => 'request_too_large', 'message' => 'Request body too large' })
    end

    it 'is answered when it is exactly at the limit' do
      post_chunked(ping_of(limit))

      expect(response).to have_http_status(:ok)
      expect(response.parsed_body).to eq('jsonrpc' => '2.0', 'id' => 1, 'result' => {})
    end
  end

  describe 'authentication' do
    it 'refuses a request without a key' do
      post_rpc('tools/list', headers: {})

      expect(response).to have_http_status(:unauthorized)
    end

    it 'refuses an unknown or revoked key, as the Store API does' do
      post_rpc('tools/list', headers: { 'X-Spree-Api-Key' => 'pk_unknown' })
      expect(response).to have_http_status(:unauthorized)
      expect(response.parsed_body['error']).to include('code' => 'invalid_token')

      api_key.update!(revoked_at: Time.current)
      post_rpc('tools/list')
      expect(response).to have_http_status(:unauthorized)
    end

    it 'answers for the store whose key it is' do
      other_store = create(:store)
      other_key = create(:api_key, :server_side, store: other_store)

      body = post_rpc('tools/call', { name: 'get_product', arguments: { catalog: { id: product.slug } } },
                      headers: key_headers.merge('X-Spree-Api-Key' => other_key.token))

      expect(body.dig('result', 'structuredContent', 'messages', 0, 'code')).to eq('not_found')
    end

    # With 400, not 401: a 401 tells a chat app to start a sign-in that does
    # not exist yet.
    it 'refuses an admin JWT, alone or beside a publishable key, saying to remove the header' do
      jwt = Spree::Api::V3::TestingSupport.generate_jwt(create(:admin_user),
                                                        audience: Spree::Api::V3::JwtAuthentication::JWT_AUDIENCE_ADMIN)

      post_rpc('tools/list', headers: { 'Authorization' => "Bearer #{jwt}" })
      expect(response).to have_http_status(:bad_request)

      body = post_rpc('tools/list', headers: key_headers.merge('Authorization' => "Bearer #{jwt}"))
      expect(response).to have_http_status(:bad_request)
      expect(response.headers['WWW-Authenticate']).to be_nil
      expect(body['error']).to include('code' => 'invalid_request')
      expect(body.dig('error', 'message')).to include('remove the Authorization header')
      expect(response.body).not_to match(/Spree::|ActiveRecord/)
    end

    it 'refuses a secret key, saying which key it takes' do
      secret = create(:api_key, :secret, store: store, scopes: ['read_all'])

      body = post_rpc('tools/list', headers: { 'X-Spree-Api-Key' => secret.plaintext_token })

      expect(response).to have_http_status(:unauthorized)
      expect(body.dig('error', 'message')).to include('publishable')
    end

    # A key that is not server-side is published in a browser. An agent that
    # held it would bypass the storefront's forward.
    it 'refuses a publishable key that is not server-side, naming the storefront\'s /mcp' do
      browser_key = create(:api_key, :publishable, store: store)

      body = post_rpc('tools/list', headers: key_headers.merge('X-Spree-Api-Key' => browser_key.token))

      expect(response).to have_http_status(:forbidden)
      expect(body.dig('error', 'code')).to eq('access_denied')
      expect(body.dig('error', 'message')).to include('/mcp on its storefront', 'new server-side publishable key')
    end

    context 'with an admin OAuth token' do
      let(:token) do
        application = store.oauth_applications.create!(name: 'Probe', redirect_uri: 'https://example.test/callback',
                                                       confidential: false)
        Spree::OauthAccessToken.create!(application: application, resource_owner: create(:admin_user), scopes: 'read_all',
                                        expires_in: 2.hours.to_i,
                                        resource: Spree::Api::Oauth.resource_identifier(:admin)).plaintext_token
      end

      it 'refuses it alone' do
        post_rpc('tools/list', headers: { 'Authorization' => "Bearer #{token}" })

        expect(response).to have_http_status(:bad_request)
      end

      it 'refuses it beside a publishable key, rather than answering as a guest' do
        body = post_rpc('tools/list', headers: key_headers.merge('Authorization' => "Bearer #{token}"))

        expect(response).to have_http_status(:bad_request)
        expect(body.dig('error', 'code')).to eq('invalid_request')
      end
    end
  end

  # The storefront passes an agent's Idempotency-Key on, because a signature
  # may cover it. The same key on two calls runs both.
  describe 'an Idempotency-Key header' do
    it 'neither replays nor refuses a call' do
      headers = key_headers.merge('Idempotency-Key' => 'agent-key-1')

      first = post_rpc('tools/list', headers: headers)
      second = post_rpc('tools/call', { name: 'get_store', arguments: {} }, headers: headers)

      expect(first.dig('result', 'tools')).to be_present
      expect(second.dig('result', 'structuredContent')).to be_present
      expect(response.headers['Idempotent-Replayed']).to be_nil
    end
  end

  # Agents take the storefront's address, so no key travels in the URL.
  describe 'a key at the end of the address' do
    it 'reaches no route' do
      post "/api/v3/store/mcp/#{api_key.token}", params: { jsonrpc: '2.0', id: 1, method: 'tools/list' }.to_json,
                                                 headers: { 'CONTENT_TYPE' => 'application/json' }

      expect(response).to have_http_status(:not_found)
    end

    it 'is not read from the query string or the body' do
      post_rpc('tools/list', headers: {}, path: "/api/v3/store/mcp?publishable_key=#{api_key.token}")
      expect(response).to have_http_status(:unauthorized)

      post '/api/v3/store/mcp', params: { jsonrpc: '2.0', id: 1, method: 'tools/list', publishable_key: api_key.token }.to_json,
                                headers: { 'CONTENT_TYPE' => 'application/json' }
      expect(response).to have_http_status(:unauthorized)
    end
  end

  # No server-to-client stream and no session to end: the transport answers
  # both with 405.
  describe 'GET and DELETE' do
    it 'answers 405' do
      get '/api/v3/store/mcp', headers: { 'Accept' => 'text/event-stream' }
      expect(response).to have_http_status(:method_not_allowed)
      expect(response.headers['Allow']).to eq('POST')

      delete '/api/v3/store/mcp'
      expect(response).to have_http_status(:method_not_allowed)
    end
  end

  describe 'the admin endpoint' do
    it 'does not take a publishable key' do
      post '/api/v3/admin/mcp', params: { jsonrpc: '2.0', id: 1, method: 'tools/list' }.to_json,
                                headers: key_headers.merge('CONTENT_TYPE' => 'application/json')

      expect(response).to have_http_status(:unauthorized)
    end
  end
end
