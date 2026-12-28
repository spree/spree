require 'spec_helper'

RSpec.describe 'Admin MCP rate limits', type: :request do
  use_record_fixtures

  let(:store) { @default_store }
  let(:limit) { Spree::Api::Config[:rate_limit_per_key] }
  let(:token) { oauth_token }
  let(:other_token) { oauth_token }
  # The test cache is a null store, and the limiter holds on to it from when
  # the controllers loaded, so its calls are answered by a real one instead.
  let(:counters) { ActiveSupport::Cache::MemoryStore.new }

  before do
    host! 'localhost:3000'
    %i[increment read read_counter].each do |name|
      allow(Rails.cache).to receive(name) { |*args, **options| counters.public_send(name, *args, **options) }
    end
  end

  def oauth_token
    Spree::OauthAccessToken.create!(
      application: store.oauth_applications.create!(name: 'Probe', redirect_uri: 'https://example.test/callback', confidential: false),
      resource_owner: spree_admin_users(:admin), scopes: 'write_all', expires_in: 2.hours.to_i,
      resource: Spree::Api::Oauth.resource_identifier(:admin)
    )
  end

  def bucket(caller)
    "rate-limit:api_v3:#{caller.is_a?(String) ? caller : "oauth_token:#{caller.id}"}"
  end

  def count_for(caller)
    counters.read_counter(bucket(caller)).to_i
  end

  def spend_limit(caller)
    counters.write_counter(bucket(caller), limit)
  end

  def post_rpc(method, params = {}, token: nil, ip: '203.0.113.7', headers: {})
    headers = headers.merge('CONTENT_TYPE' => 'application/json', 'REMOTE_ADDR' => ip)
    headers['Authorization'] = "Bearer #{token.try(:plaintext_token) || token}" if token
    post '/api/v3/admin/mcp', params: { jsonrpc: '2.0', id: 1, method: method, params: params }.to_json, headers: headers
    response.parsed_body
  end

  def call_tool(name, arguments, **)
    post_rpc('tools/call', { name: name, arguments: arguments }, **)['result']
  end

  def search(**)
    call_tool('search_resources', { resource: 'products' }, **)
  end

  it 'counts a tool call once, against its token and no address' do
    expect(search(token: token)['isError']).to be(false)

    expect(count_for(token)).to eq(1)
    expect(count_for('203.0.113.7')).to eq(0)
    expect(response.headers['X-RateLimit-Remaining']).to eq((limit - 1).to_s)
  end

  it 'counts a tool that calls no endpoint once' do
    expect(call_tool('describe_reporting', {}, token: token)['isError']).to be(false)

    expect(count_for(token)).to eq(1)
  end

  it 'does not count a request that calls no tool' do
    post_rpc('tools/list', token: token)

    expect(response).to have_http_status(:ok)
    expect(count_for(token)).to eq(0)
  end

  it 'refuses a token past its limit and still serves another from the same address' do
    spend_limit(token)

    expect(search(token: token)['isError']).to be(true)
    expect(search(token: other_token)['isError']).to be(false)
  end

  it 'refuses a tool that calls no endpoint once the limit is reached, saying when to retry' do
    spend_limit(token)

    result = call_tool('describe_reporting', {}, token: token)

    expect(result['isError']).to be(true)
    expect(result['content'].first['text']).to include('Retry after 60 seconds.')
  end

  it 'lets a tool that calls an endpoint use the last place' do
    counters.write_counter(bucket(token), limit - 1)

    expect(search(token: token)['isError']).to be(false)
    expect(search(token: token)['isError']).to be(true)
  end

  describe Spree::Mcp::RateLimit do
    let(:context) do
      Spree::AgentTools::Context.new(store: store, user: spree_admin_users(:admin), request_headers: {
        'HTTP_AUTHORIZATION' => "Bearer #{token.plaintext_token}", 'HTTP_HOST' => 'localhost:3000'
      })
    end
    let(:rate_limit) { described_class.new(bucket(token), limit: limit) }

    it 'gives the last place to one of two calls made at the same time' do
      counters.write_counter(bucket(token), limit - 1)
      overlapping = nil

      first = rate_limit.count(context) do
        overlapping = rate_limit.count(context.dup) { :ran }
        :ran
      end

      expect(first).to eq(:ran)
      expect(overlapping[:error]).to include('Retry after 60 seconds.')
    end

    it 'counts every further Admin API call a tool makes, and refuses one past the limit' do
      counters.write_counter(bucket(token), limit - 2)
      dispatch = Spree::AgentTools::ApiDispatch.new(context)

      answers = rate_limit.count(context) do
        Array.new(3) { dispatch.call(method: :get, path: '/api/v3/admin/products') }
      end

      expect(answers.map(&:status)).to eq([200, 200, 429])
      expect(answers.last.error_message).to include('Retry after 60 seconds.')
    end
  end

  # Answering "not found" or an empty list would tell the agent that a file
  # it may read is gone.
  it 'says when to retry when a file is listed or read past the limit' do
    spend_limit(token)

    errors = [
      post_rpc('resources/list', token: token),
      post_rpc('resources/read', { uri: 'spree+export://exp_1' }, token: token),
      post_rpc('resources/read', { uri: 'spree+invoice://invc_1' }, token: token)
    ].map { |answer| answer.dig('error', 'message') }

    expect(errors).to all(include('Retry after 60 seconds.'))
  end

  it 'counts against the token when a secret key is sent beside it' do
    key = create_api_key(name: 'Beside', store: store, scopes: ['write_all'])

    call_tool('describe_reporting', {}, token: token, headers: { 'X-Spree-Api-Key' => key.plaintext_token })

    expect(count_for(token)).to eq(1)
  end

  it 'gives dispatched calls the address the client called from' do
    addresses = []
    callback = ->(*, payload) { addresses << [payload[:request].path, payload[:request].remote_ip] }

    ActiveSupport::Notifications.subscribed(callback, 'start_processing.action_controller') { search(token: token) }

    expect(addresses).to include(['/api/v3/admin/products', '203.0.113.7'])
  end

  describe 'without a live token' do
    it 'counts under the address, whatever the token' do
      post_rpc('tools/list')
      post_rpc('tools/list', token: 'made-up-1')
      post_rpc('tools/list', token: 'made-up-2')

      expect(response).to have_http_status(:unauthorized)
      expect(count_for('203.0.113.7')).to eq(3)
    end

    it 'refuses an address past its limit, and no other address' do
      spend_limit('203.0.113.7')

      post_rpc('tools/list')
      expect(response).to have_http_status(:too_many_requests)
      expect(response.headers['Retry-After']).to eq('60')

      post_rpc('tools/list', ip: '198.51.100.1')
      expect(response).to have_http_status(:unauthorized)
    end
  end
end
