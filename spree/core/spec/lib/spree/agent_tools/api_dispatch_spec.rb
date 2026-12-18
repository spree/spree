require 'spec_helper'

# Which of the caller's headers a dispatched call repeats. The call itself
# runs against the API engine's routes, covered in spree_api.
RSpec.describe Spree::AgentTools::ApiDispatch do
  let(:store) { @default_store }

  def dispatched_env(request_headers, rack_env = {})
    context = Spree::AgentTools::Context.new(store: store, api_key: build(:api_key, :publishable, store: store),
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

  it 'repeats the credential and host, plus the channel and address when the caller has them' do
    env = dispatched_env(
      'HTTP_X_SPREE_API_KEY' => 'pk_test', 'HTTP_HOST' => 'shop.example.com',
      'HTTP_X_SPREE_CHANNEL' => 'wholesale', 'REMOTE_ADDR' => '203.0.113.5'
    )

    expect(env).to include('HTTP_X_SPREE_API_KEY' => 'pk_test', 'HTTP_HOST' => 'shop.example.com',
                           'HTTP_X_SPREE_CHANNEL' => 'wholesale', 'REMOTE_ADDR' => '203.0.113.5',
                           'REQUEST_METHOD' => 'GET', 'PATH_INFO' => '/api/v3/store/products', 'QUERY_STRING' => 'limit=5')
  end

  it 'adds no channel or address when the caller has none, and nothing the caller sent besides' do
    env = dispatched_env('HTTP_AUTHORIZATION' => 'Bearer token', 'HTTP_HOST' => 'shop.example.com',
                         'HTTP_X_SPREE_TOKEN' => 'cart-token', 'HTTP_COOKIE' => 'session=1')

    expect(env).to include('HTTP_AUTHORIZATION' => 'Bearer token')
    expect(env.keys).not_to include('HTTP_X_SPREE_CHANNEL', 'HTTP_X_SPREE_TOKEN', 'HTTP_COOKIE')
    expect(env).not_to have_key('REMOTE_ADDR')
  end

  # An endpoint tells the calls it makes in this process what a request from
  # outside cannot: facts about a shopper's agent, that the request was
  # already counted. Copied as they are, whatever they are called.
  it 'copies every environment entry the context carries' do
    env = dispatched_env({ 'HTTP_HOST' => 'shop.example.com' },
                         { 'spree.agent.user_agent' => 'Agent/1.0', 'spree.rate_limit.counted' => true })

    expect(env).to include('spree.agent.user_agent' => 'Agent/1.0', 'spree.rate_limit.counted' => true)
  end
end
