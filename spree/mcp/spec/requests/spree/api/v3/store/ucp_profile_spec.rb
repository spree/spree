require 'spec_helper'

RSpec.describe 'Store UCP profile', type: :request do
  let(:store) { @default_store }
  # The storefront reads the profile with its own key, which is server-side.
  let(:storefront_key) { create(:api_key, :server_side, store: store) }
  let(:headers) { { 'X-Spree-Api-Key' => storefront_key.token } }
  let(:agentic) { store.agentic_channel }
  let!(:agentic_key) { create(:api_key, :publishable, store: store, channel: agentic) }

  it 'names the MCP endpoint with the store\'s Agentic key, never the caller\'s' do
    host! 'spree-api.internal'
    get '/api/v3/store/ucp_profile', headers: headers

    expect(response).to have_http_status(:ok)
    service = response.parsed_body.dig('ucp', 'services', 'dev.ucp.shopping', 0)
    expect(service).to include('transport' => 'mcp', 'endpoint' => "#{store.formatted_url}/api/v3/store/mcp/#{agentic_key.token}")
    expect(response.body).not_to include(storefront_key.token)
  end

  it 'offers the catalog capabilities built so far, and no payment handler' do
    get '/api/v3/store/ucp_profile', headers: headers

    ucp = response.parsed_body['ucp']
    expect(ucp['version']).to eq(Spree::AgentTools::Shopping::Ucp::VERSION)
    expect(ucp['capabilities'].keys).to contain_exactly('dev.ucp.shopping.catalog.search', 'dev.ucp.shopping.catalog.lookup')
    expect(ucp['payment_handlers']).to eq({})
  end

  # A key bound to an inactive channel is refused, so publishing it would
  # send agents to an endpoint that turns them away.
  it 'publishes no key while the Agentic channel is inactive' do
    agentic.update!(active: false)

    get '/api/v3/store/ucp_profile', headers: headers

    expect(response).to have_http_status(:not_found)
  end

  it 'never publishes a server-side key, even one bound to the Agentic channel' do
    agentic.api_keys.each(&:revoke!)
    create(:api_key, :server_side, store: store, channel: agentic)

    get '/api/v3/store/ucp_profile', headers: headers

    expect(response).to have_http_status(:not_found)
    expect(response.parsed_body.dig('error', 'message')).to include('Agentic Shopping')
  end

  it 'needs a publishable key, as the Store API does' do
    get '/api/v3/store/ucp_profile'

    expect(response).to have_http_status(:unauthorized)
  end
end
