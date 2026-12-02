require 'spec_helper'

# The shopper's endpoint, from the header down: the publishable key it takes,
# the credentials it refuses, the tools it offers and what a call returns.
RSpec.describe 'Store MCP endpoint', type: :request do
  let(:store) { @default_store }
  let(:api_key) { create(:api_key, :publishable, store: store) }
  let(:key_headers) { { 'X-Spree-Api-Key' => api_key.token } }

  let!(:product) { create(:product, store: store, status: 'active', name: 'Linen Shirt', cost_price: 7) }
  let!(:draft_product) { create(:product, store: store, status: 'draft', name: 'Linen Draft') }

  def post_rpc(method, params = nil, headers: key_headers)
    message = { jsonrpc: '2.0', id: 1, method: method }
    message[:params] = params if params

    post '/api/v3/store/mcp', params: message.to_json, headers: { 'CONTENT_TYPE' => 'application/json' }.merge(headers)
    response.parsed_body
  end

  def call_tool(name, arguments = {})
    post_rpc('tools/call', { name: name, arguments: arguments })['result']
  end

  describe 'initialize' do
    it 'names the store server and tells the model where to start' do
      result = post_rpc('initialize', { protocolVersion: '2025-06-18', capabilities: {},
                                        clientInfo: { name: 'rspec', version: '1' } })['result']

      expect(result.dig('serverInfo', 'name')).to eq('spree-store')
      expect(result['instructions']).to include('search_products')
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
      result = call_tool('search_products', { query: 'Linen' })

      ids = result.dig('structuredContent', 'records').pluck('id')
      expect(ids).to eq([product.prefixed_id])
      expect(result['isError']).to be(false)
    end

    it 'reads a product by slug through the Store serializer, without back-office fields' do
      result = call_tool('get_product', { id: product.slug, expand: ['variants'] })
      payload = result['structuredContent']

      expect(payload['id']).to eq(product.prefixed_id)
      expect(payload['variants']).to be_present
      expect(result['content'].first['text']).not_to include('cost_price')
    end

    # The channel a client names reaches the Store API, which shows only
    # what that storefront publishes.
    it 'answers for the channel the client names' do
      # A code without an underscore: `channel_1` would read as a prefixed id.
      channel = create(:channel, store: store, code: 'wholesale')

      body = post_rpc('tools/call', { name: 'get_product', arguments: { id: product.slug } },
                      headers: key_headers.merge('X-Spree-Channel' => channel.code))

      expect(body.dig('result', 'isError')).to be(true)
      expect(call_tool('get_product', { id: product.slug })['isError']).to be(false)
    end

    it 'cannot read a draft product' do
      result = call_tool('get_product', { id: draft_product.prefixed_id })

      expect(result['isError']).to be(true)
      expect(result['content'].first['text']).to match(/not found/i)
    end

    it 'does not run an admin tool by name' do
      body = post_rpc('tools/call', { name: 'search_resources', arguments: { resource: 'products' } })

      expect(body['result']).to be_nil
      expect(body.dig('error', 'data')).to include('search_resources')
    end

    # The Store API counts each request against the caller's own bucket: the
    # key and the client address. A dispatched call has no address of its
    # own, so without the caller's every agent would share one bucket.
    it 'counts each dispatched call against the caller, not a shared bucket' do
      buckets = []
      allow_any_instance_of(Spree::Api::V3::BaseController).to(
        receive(:rate_limit_bucket).and_wrap_original { |original| original.call.tap { |bucket| buckets << bucket } }
      )

      call_tool('get_store')

      expect(buckets.uniq).to eq(["#{api_key.token}:127.0.0.1"])
    end
  end

  describe 'authentication' do
    it 'refuses a request without a key' do
      post_rpc('tools/list', headers: {})

      expect(response).to have_http_status(:unauthorized)
    end

    it 'refuses a secret key, saying which key it takes' do
      secret = create(:api_key, :secret, store: store, scopes: ['read_all'])

      body = post_rpc('tools/list', headers: { 'X-Spree-Api-Key' => secret.plaintext_token })

      expect(response).to have_http_status(:unauthorized)
      expect(body.dig('error', 'message')).to include('publishable')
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

  describe 'the admin endpoint' do
    it 'does not take a publishable key' do
      post '/api/v3/admin/mcp', params: { jsonrpc: '2.0', id: 1, method: 'tools/list' }.to_json,
                                headers: key_headers.merge('CONTENT_TYPE' => 'application/json')

      expect(response).to have_http_status(:unauthorized)
    end
  end
end
