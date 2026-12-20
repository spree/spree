require 'spec_helper'

RSpec.describe 'Store UCP profile', type: :request do
  let(:store) { create(:store) }
  # The storefront reads the profile with its own key, which is server-side.
  let(:storefront_key) { create(:api_key, :server_side, store: store) }
  let(:headers) { { 'X-Spree-Api-Key' => storefront_key.token } }

  before { store.update!(preferred_storefront_url: 'https://shop.example.com') }

  it 'names the allowed origin\'s /mcp, with one slash, when the store has no storefront URL' do
    store.update!(preferred_storefront_url: nil)
    store.allowed_origins.destroy_all
    create(:allowed_origin, store: store, origin: 'https://origin.example.com/')

    get '/api/v3/store/ucp_profile', headers: headers

    expect(response.parsed_body.dig('ucp', 'services', 'dev.ucp.shopping', 0, 'endpoint')).to eq('https://origin.example.com/mcp')
  end

  it 'names the storefront\'s /mcp as the endpoint, with no key in it' do
    host! 'spree-api.internal'
    get '/api/v3/store/ucp_profile', headers: headers

    expect(response).to have_http_status(:ok)
    service = response.parsed_body.dig('ucp', 'services', 'dev.ucp.shopping', 0)
    expect(service).to include('transport' => 'mcp', 'endpoint' => 'https://shop.example.com/mcp')
    expect(response.body).not_to include(storefront_key.token)
    expect(response.body).not_to include('pk_')
    expect(response.body).not_to include('spree-api.internal')
  end

  it 'offers the catalog capabilities built so far, and no payment handler' do
    get '/api/v3/store/ucp_profile', headers: headers

    ucp = response.parsed_body['ucp']
    expect(ucp['version']).to eq(Spree::AgentTools::Shopping::Ucp::VERSION)
    expect(ucp['capabilities'].keys).to contain_exactly('dev.ucp.shopping.catalog.search', 'dev.ucp.shopping.catalog.lookup')
    expect(ucp['payment_handlers']).to eq({})
  end

  it 'answers 404 for a store with no storefront address' do
    store.update!(preferred_storefront_url: nil)
    store.allowed_origins.destroy_all

    get '/api/v3/store/ucp_profile', headers: headers

    expect(response).to have_http_status(:not_found)
    expect(response.parsed_body.dig('error', 'message')).to include('no storefront address')
  end

  it 'refuses a publishable key that is not server-side before building anything, as the endpoint does' do
    expect(Spree::AgentTools::Shopping::Ucp).not_to receive(:profile)

    get '/api/v3/store/ucp_profile', headers: { 'X-Spree-Api-Key' => create(:api_key, :publishable, store: store).token }

    expect(response).to have_http_status(:forbidden)
    expect(response.parsed_body.dig('error', 'code')).to eq('access_denied')
    expect(response.parsed_body.dig('error', 'message')).to include('new server-side publishable key')
  end

  it 'refuses a secret key' do
    secret = create(:api_key, :secret, store: store, scopes: ['read_all'])

    get '/api/v3/store/ucp_profile', headers: { 'X-Spree-Api-Key' => secret.plaintext_token }

    expect(response).to have_http_status(:unauthorized)
  end

  it 'needs a publishable key, as the Store API does' do
    get '/api/v3/store/ucp_profile'

    expect(response).to have_http_status(:unauthorized)
  end
end
