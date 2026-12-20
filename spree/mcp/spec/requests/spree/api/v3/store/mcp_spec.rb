require 'spec_helper'

# The shopper's endpoint, from the header down: the publishable key it takes,
# the credentials it refuses, the tools it offers and what a call returns.
RSpec.describe 'Store MCP endpoint', type: :request do
  let(:store) { @default_store }
  let(:api_key) { create(:api_key, :publishable, store: store) }
  let(:key_headers) { { 'X-Spree-Api-Key' => api_key.token } }

  let!(:product) { create(:product, store: store, status: 'active', name: 'Linen Shirt', cost_price: 7) }
  let!(:draft_product) { create(:product, store: store, status: 'draft', name: 'Linen Draft') }

  # A key bound to no channel reads the store's Agentic channel.
  before { create(:product_publication, product: product, channel: store.agentic_channel) }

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

    describe 'the channel' do
      let(:agentic) { store.agentic_channel }
      # On the default channel only.
      let!(:default_only) { create(:product, store: store, status: 'active', name: 'Wool Scarf') }

      it 'is the store\'s Agentic channel for a key bound to none' do
        expect(ucp('get_product', { id: default_only.slug }).dig('messages', 0, 'code')).to eq('not_found')

        create(:product_publication, product: default_only, channel: agentic)
        expect(ucp('get_product', { id: default_only.slug })['product']).to be_present
      end

      # Whatever its code: a merchant can rename it.
      it 'is the channel the store points at, not one found by its code' do
        agentic.update!(code: 'agents')

        expect(ucp('get_product', { id: product.slug })['product']).to be_present
        expect(ucp('get_product', { id: default_only.slug }).dig('messages', 0, 'code')).to eq('not_found')
      end

      it 'is the default channel when the Agentic channel is inactive' do
        agentic.update!(active: false)

        expect(ucp('get_product', { id: default_only.slug })['product']).to be_present
      end

      it 'is the key\'s own when it is bound to one, even with an Agentic channel' do
        wholesale = create(:channel, store: store, code: 'wholesale')
        create(:product_publication, product: default_only, channel: wholesale)
        bound_key = create(:api_key, :publishable, store: store, channel: wholesale)

        expect(ucp('get_product', { id: default_only.slug }, headers: { 'X-Spree-Api-Key' => bound_key.token })['product']).to be_present
      end

      # Tools never choose a channel, and neither does the agent.
      it 'is not one the client names' do
        create(:channel, store: store, code: 'wholesale')

        answer = ucp('get_product', { id: product.slug }, headers: key_headers.merge('X-Spree-Channel' => 'wholesale'))

        expect(answer['product']).to be_present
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

        expect(keys).to eq(["rate-limit:store_mcp:#{api_key.token}:127.0.0.1"])
      end

      it 'refuses a request over the limit' do
        allow(Rails.cache).to receive(:increment).and_call_original
        allow(Rails.cache).to receive(:increment).with(start_with('rate-limit:store_mcp:'), any_args).
          and_return(Spree::Api::Config[:rate_limit_store_mcp] + 1)

        post_rpc('tools/list')

        expect(response).to have_http_status(:too_many_requests)
        expect(response.headers['X-RateLimit-Limit']).to eq(Spree::Api::Config[:rate_limit_store_mcp].to_s)
      end

      # Only a server-side key may name a buyer, and this endpoint takes none.
      it 'never reads X-Spree-Buyer-IP' do
        keys = counted_scopes { post_rpc('tools/list', headers: key_headers.merge('X-Spree-Buyer-IP' => '198.51.100.7')) }

        expect(keys).to eq(["rate-limit:store_mcp:#{api_key.token}:127.0.0.1"])
      end

      # Set in the Rack environment, which a request from outside cannot
      # reach: its headers arrive as HTTP_*.
      it 'cannot be skipped by a header' do
        keys = counted_scopes do
          get '/api/v3/store/store', headers: key_headers.merge('spree.rate_limit.counted' => 'true')
        end

        expect(keys).to eq(["rate-limit:api_v3:#{api_key.token}:127.0.0.1"])
      end
    end

    # A dispatched call carries the key, the host, the channel and the
    # address, and nothing else the caller sent: no cart token, no cookie,
    # no proxy header.
    it 'forwards none of the caller\'s other headers' do
      dispatched = []
      allow(Rails.application).to receive(:call).and_wrap_original do |original, env|
        dispatched << env.dup if env['PATH_INFO'] == '/api/v3/store/store'
        original.call(env)
      end

      post '/api/v3/store/mcp',
           params: { jsonrpc: '2.0', id: 1, method: 'tools/call', params: { name: 'get_store', arguments: {} } }.to_json,
           headers: key_headers.merge('CONTENT_TYPE' => 'application/json', 'X-Spree-Token' => 'cart-token',
                                      'Cookie' => 'session=1', 'X-Forwarded-For' => '198.51.100.9')

      expect(dispatched.size).to eq(1)
      headers = dispatched.first.keys.grep(/\AHTTP_/)
      expect(headers).to contain_exactly('HTTP_X_SPREE_API_KEY', 'HTTP_HOST', 'HTTP_ACCEPT', 'HTTP_X_SPREE_CHANNEL')
      expect(dispatched.first['HTTP_X_SPREE_CHANNEL']).to eq(store.agentic_channel.prefixed_id)
      expect(dispatched.first['REQUEST_METHOD']).to eq('GET')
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
      expect(conversations).to eq(['ip:127.0.0.1'])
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
      other_key = create(:api_key, :publishable, store: other_store)

      body = post_rpc('tools/call', { name: 'get_product', arguments: { catalog: { id: product.slug } } },
                      headers: { 'X-Spree-Api-Key' => other_key.token })

      expect(body.dig('result', 'structuredContent', 'messages', 0, 'code')).to eq('not_found')
    end

    it 'refuses an admin JWT, alone or beside a publishable key' do
      jwt = Spree::Api::V3::TestingSupport.generate_jwt(create(:admin_user),
                                                        audience: Spree::Api::V3::JwtAuthentication::JWT_AUDIENCE_ADMIN)

      post_rpc('tools/list', headers: { 'Authorization' => "Bearer #{jwt}" })
      expect(response).to have_http_status(:unauthorized)

      body = post_rpc('tools/list', headers: key_headers.merge('Authorization' => "Bearer #{jwt}"))
      expect(response).to have_http_status(:unauthorized)
      expect(body['error']).to include('code' => 'invalid_token')
      expect(response.body).not_to match(/Spree::|ActiveRecord/)
    end

    it 'refuses a secret key, saying which key it takes' do
      secret = create(:api_key, :secret, store: store, scopes: ['read_all'])

      body = post_rpc('tools/list', headers: { 'X-Spree-Api-Key' => secret.plaintext_token })

      expect(response).to have_http_status(:unauthorized)
      expect(body.dig('error', 'message')).to include('publishable')
    end

    # A storefront's own key, which must never be handed to an agent.
    it 'refuses a server-side key' do
      server_key = create(:api_key, :server_side, store: store)

      body = post_rpc('tools/list', headers: { 'X-Spree-Api-Key' => server_key.token })

      expect(response).to have_http_status(:forbidden)
      expect(body.dig('error', 'code')).to eq('access_denied')
      expect(body.dig('error', 'message')).to include('server-side')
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

        expect(response).to have_http_status(:unauthorized)
      end

      it 'refuses it beside a publishable key, rather than answering as a guest' do
        body = post_rpc('tools/list', headers: key_headers.merge('Authorization' => "Bearer #{token}"))

        expect(response).to have_http_status(:unauthorized)
        expect(body.dig('error', 'code')).to eq('invalid_token')
      end
    end
  end

  # A chat app's custom connector is given a URL and nothing else, so the key
  # can be its last segment.
  describe 'with the publishable key in the URL' do
    let(:url) { "/api/v3/store/mcp/#{api_key.token}" }
    # What a Streamable HTTP client sends besides the body.
    let(:connector_headers) { { 'Accept' => 'application/json, text/event-stream' } }

    def rpc_at_url(method, params = nil, headers: connector_headers, path: url)
      post_rpc(method, params, headers: headers, path: path)
    end

    it 'serves a connector from initialize to a tool call' do
      init = rpc_at_url('initialize', { protocolVersion: '2025-06-18', capabilities: {},
                                        clientInfo: { name: 'connector', version: '1' } })
      expect(init.dig('result', 'serverInfo', 'name')).to eq('spree-store')

      post url, params: { jsonrpc: '2.0', method: 'notifications/initialized' }.to_json,
                headers: connector_headers.merge('CONTENT_TYPE' => 'application/json', 'MCP-Protocol-Version' => '2025-06-18')
      expect(response).to have_http_status(:accepted)

      tools = rpc_at_url('tools/list').dig('result', 'tools').pluck('name')
      expect(tools).to include('search_catalog')

      result = rpc_at_url('tools/call', { name: 'search_catalog', arguments: { catalog: { query: 'Linen' } } })['result']
      expect(result['isError']).to be(false)
      expect(result.dig('structuredContent', 'products').pluck('id')).to eq([product.prefixed_id])
    end

    it 'forwards the key to the dispatched Store API call in its header' do
      dispatched = []
      allow(Rails.application).to receive(:call).and_wrap_original do |original, env|
        dispatched << env.dup if env['PATH_INFO'] == '/api/v3/store/store'
        original.call(env)
      end

      rpc_at_url('tools/call', { name: 'get_store', arguments: {} })

      expect(dispatched.size).to eq(1)
      expect(dispatched.first['HTTP_X_SPREE_API_KEY']).to eq(api_key.token)
    end

    it 'counts the request against the key, as the header does' do
      buckets = []
      allow_any_instance_of(Spree::Api::V3::BaseController).to(
        receive(:rate_limit_bucket).and_wrap_original { |original| original.call.tap { |bucket| buckets << bucket } }
      )

      rpc_at_url('tools/call', { name: 'get_store', arguments: {} })

      expect(buckets.uniq).to eq(["#{api_key.token}:127.0.0.1"])
    end

    it 'answers for the store whose key it is' do
      other_key = create(:api_key, :publishable, store: create(:store))

      body = rpc_at_url('tools/call', { name: 'get_product', arguments: { catalog: { id: product.slug } } },
                        path: "/api/v3/store/mcp/#{other_key.token}")

      expect(body.dig('result', 'structuredContent', 'messages', 0, 'code')).to eq('not_found')
    end

    it 'answers for the channel a key is bound to' do
      channel = create(:channel, store: store, code: 'wholesale')
      bound_key = create(:api_key, :publishable, store: store, channel: channel)

      body = rpc_at_url('tools/call', { name: 'get_product', arguments: { catalog: { id: product.slug } } },
                        path: "/api/v3/store/mcp/#{bound_key.token}")

      expect(body.dig('result', 'structuredContent', 'messages', 0, 'code')).to eq('not_found')
    end

    describe 'a key that does not authenticate' do
      def refusal_for(token)
        rpc_at_url('tools/list', path: "/api/v3/store/mcp/#{token}")
        expect(response).to have_http_status(:unauthorized)
        expect(response.body).not_to include(token)
        response.parsed_body['error']
      end

      it 'names an unknown publishable key' do
        error = refusal_for('pk_unknown123')

        expect(error).to include('code' => 'invalid_token')
        expect(error['message']).to include('unknown or revoked')
      end

      it 'names a revoked one' do
        token = api_key.token
        api_key.update!(revoked_at: Time.current)

        expect(refusal_for(token)['message']).to include('unknown or revoked')
      end

      it 'names a secret key and says to revoke it' do
        secret = create(:api_key, :secret, store: store, scopes: ['read_all'])

        error = refusal_for(secret.plaintext_token)

        expect(error).to include('code' => 'invalid_token')
        expect(error['message']).to include('secret API key', 'revoke')
      end

      it 'names anything else' do
        expect(refusal_for('not-a-key')['message']).to include('publishable API key (pk_...)')
      end
    end

    it 'is not read from the query string or the body' do
      post_rpc('tools/list', headers: {}, path: "/api/v3/store/mcp?publishable_key=#{api_key.token}")
      expect(response).to have_http_status(:unauthorized)

      post '/api/v3/store/mcp', params: { jsonrpc: '2.0', id: 1, method: 'tools/list', publishable_key: api_key.token }.to_json,
                                headers: { 'CONTENT_TYPE' => 'application/json' }
      expect(response).to have_http_status(:unauthorized)
    end

    # The header is the documented way, so it decides when both are sent.
    describe 'beside the header' do
      it 'yields to a header that authenticates' do
        rpc_at_url('tools/list', headers: key_headers, path: '/api/v3/store/mcp/not-a-key')

        expect(response).to have_http_status(:ok)
      end

      it 'does not rescue a header that does not' do
        rpc_at_url('tools/list', headers: { 'X-Spree-Api-Key' => 'pk_unknown' })

        expect(response).to have_http_status(:unauthorized)
      end
    end

    it 'still refuses an Authorization header' do
      body = rpc_at_url('tools/list', headers: { 'Authorization' => 'Bearer something' })

      expect(response).to have_http_status(:unauthorized)
      expect(body.dig('error', 'message')).to include('end of its URL')
    end
  end

  # No server-to-client stream and no session to end: the transport answers
  # both with 405, at either address.
  describe 'GET and DELETE' do
    %w[/api/v3/store/mcp /api/v3/store/mcp/pk_anything].each do |path|
      it "answers 405 at #{path}" do
        get path, headers: { 'Accept' => 'text/event-stream' }
        expect(response).to have_http_status(:method_not_allowed)
        expect(response.headers['Allow']).to eq('POST')

        delete path
        expect(response).to have_http_status(:method_not_allowed)
      end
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
