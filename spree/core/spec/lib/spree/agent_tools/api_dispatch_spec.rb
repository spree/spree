require 'spec_helper'

# Which of the caller's headers a dispatched call repeats. The call itself
# runs against the API engine's routes, covered in spree_api.
RSpec.describe Spree::AgentTools::ApiDispatch do
  let(:store) { @default_store }

  def dispatched_env(request_headers, rack_env = {})
    context = Spree::AgentTools::Context.new(store: store, api_key: Spree::ApiKey.new(
      name: 'API key 1',
      server_side: false,
      key_type: 'publishable',
      store: store
    ),
                                             request_headers: request_headers, rack_env: rack_env)
    env = nil
    allow(Rails.application).to receive(:call) do |received|
      env = received
      [200, { 'Content-Type' => 'application/json' }, ['{"data":[]}']]
    end

    response = described_class.new(context).call(method: :get, path: '/api/v3/store/products', params: { limit: 5 })
    expect(response).to be_success
    env
  end

  it 'repeats the credential and host, and nothing else the caller sent' do
    env = dispatched_env('HTTP_AUTHORIZATION' => 'Bearer token', 'HTTP_X_SPREE_API_KEY' => 'pk_test', 'HTTP_HOST' => 'shop.example.com',
                         'HTTP_X_SPREE_CHANNEL' => 'wholesale', 'HTTP_X_SPREE_TOKEN' => 'cart-token', 'HTTP_COOKIE' => 'session=1',
                         'REMOTE_ADDR' => '203.0.113.5')

    expect(env).to include('HTTP_AUTHORIZATION' => 'Bearer token', 'HTTP_X_SPREE_API_KEY' => 'pk_test',
                           'HTTP_HOST' => 'shop.example.com', 'REQUEST_METHOD' => 'GET',
                           'PATH_INFO' => '/api/v3/store/products', 'QUERY_STRING' => 'limit=5')
    expect(env.keys).not_to include('HTTP_X_SPREE_CHANNEL', 'HTTP_X_SPREE_TOKEN', 'HTTP_COOKIE')
    expect(env['REMOTE_ADDR']).not_to eq('203.0.113.5')
  end

  # An endpoint tells the calls it makes in this process what a request from
  # outside cannot: facts about a shopper's agent, that the request was
  # already counted. Copied as they are, whatever they are called.
  it 'copies every environment entry the context carries' do
    env = dispatched_env({ 'HTTP_HOST' => 'shop.example.com' },
                         { 'spree.agent.user_agent' => 'Agent/1.0', 'HTTP_X_SPREE_CHANNEL' => 'ch_1', 'REMOTE_ADDR' => '203.0.113.5' })

    expect(env).to include('spree.agent.user_agent' => 'Agent/1.0', 'HTTP_X_SPREE_CHANNEL' => 'ch_1', 'REMOTE_ADDR' => '203.0.113.5')
  end

  # An app whose errors are served by a route rewrites the matched route on
  # the way to the error page; a report would then name that page.
  describe 'the route a call announces' do
    def announced_route(pattern)
      context = Spree::AgentTools::Context.new(store: store, api_key: Spree::ApiKey.new(
        name: 'API key 2',
        server_side: false,
        key_type: 'publishable',
        store: store
      ),
                                               request_headers: { 'HTTP_HOST' => 'shop.example.com' })
      allow(Rails.application).to receive(:call) do |env|
        env['action_dispatch.route'] = instance_double(ActionDispatch::Journey::Route, path: double(spec: pattern))
        [500, { 'Content-Type' => 'application/json' }, ['{}']]
      end
      payloads = []
      ActiveSupport::Notifications.subscribed(->(*, payload) { payloads << payload }, 'dispatch.spree_agent_tools') do
        described_class.new(context).call(method: :get, path: '/api/v3/store/products/linen')
      end
      payloads.sole[:route]
    end

    it 'is the pattern of the route that answered' do
      expect(announced_route('/api/v3/store/products/:id(.:format)')).to eq('/api/v3/store/products/:id')
    end

    it 'is left out when that route does not fit the path called' do
      expect(announced_route('/500(.:format)')).to be_nil
    end
  end
end
