require 'spec_helper'

# A product links to the storefront, which can be connected or moved without
# touching the product: a guest's cached answer must not survive that.
RSpec.describe 'Store API product caching and the storefront address', type: :request do
  use_record_fixtures

  include_context 'API v3 Store'

  let!(:product) { spree_products(:shirt).tap { |product| product.update!(status: 'active') } }
  let(:headers) { { 'X-Spree-Api-Key' => api_key.token } }

  it 'answers a revalidation in full once the storefront address changes' do
    get "/api/v3/store/products/#{product.slug}", headers: headers
    etag = response.headers['ETag']
    expect(response.parsed_body['storefront_url']).to be_nil

    get "/api/v3/store/products/#{product.slug}", headers: headers.merge('If-None-Match' => etag)
    expect(response).to have_http_status(:not_modified)

    store.update_column(:preferences, store.preferences.merge(storefront_url: 'https://shop.example.com'))

    get "/api/v3/store/products/#{product.slug}", headers: headers.merge('If-None-Match' => etag)
    expect(response).to have_http_status(:ok)
    expect(response.parsed_body['storefront_url']).to eq("https://shop.example.com/products/#{product.slug}")
  end

  # A client that revalidates by date alone sees no ETag to compare.
  it 'sends no Last-Modified, so a date never answers 304 across a change' do
    get "/api/v3/store/products/#{product.slug}", headers: headers

    expect(response.headers['Last-Modified']).to be_nil
    expect(response.headers['ETag']).to be_present
  end

  it 'changes the list\'s validator too' do
    get '/api/v3/store/products', headers: headers
    etag = response.headers['ETag']

    store.update_column(:preferences, store.preferences.merge(storefront_url: 'https://shop.example.com'))

    get '/api/v3/store/products', headers: headers.merge('If-None-Match' => etag)
    expect(response).to have_http_status(:ok)
  end
end
