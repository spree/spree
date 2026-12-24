require 'spec_helper'

RSpec.describe 'Retrying a cart token replacement', type: :request do
  include_context 'API v3 Store guest'

  let(:cart) { Spree::Cart.create!(currency: 'USD', store: store, user: nil, email: 'buyer@example.com') }
  let(:old_token) { cart.token }
  let(:path) { "/api/v3/store/carts/#{cart.prefixed_id}/token" }

  around do |example|
    original_cache = Rails.cache
    Rails.cache = ActiveSupport::Cache::MemoryStore.new
    example.run
  ensure
    Rails.cache = original_cache
  end

  def replace_token(token:, key: nil, api_key_token: api_key.token)
    request_headers = { 'x-spree-api-key' => api_key_token, 'x-spree-token' => token }
    request_headers['Idempotency-Key'] = key if key
    patch path, headers: request_headers, as: :json
  end

  before do
    old_token
    replace_token(token: old_token, key: 'continue-1')
    expect(response).to have_http_status(:ok)
  end

  let!(:new_token) { response.parsed_body['token'] }

  it 'answers a retry with the same key, publishable key and old token with the same new token' do
    replace_token(token: old_token, key: 'continue-1')

    expect(response).to have_http_status(:ok)
    expect(response.headers['Idempotent-Replayed']).to eq('true')
    expect(response.parsed_body['token']).to eq(new_token)
    expect(cart.reload.token).to eq(new_token)
  end

  it 'refuses the old token without an Idempotency-Key' do
    replace_token(token: old_token)

    expect(response).to have_http_status(:forbidden)
    expect(response.body).not_to include(new_token)
  end

  it 'refuses the old token with a different Idempotency-Key' do
    replace_token(token: old_token, key: 'continue-2')

    expect(response).to have_http_status(:forbidden)
    expect(response.body).not_to include(new_token)
  end

  it 'refuses the old token from another publishable key, even with the same Idempotency-Key' do
    other_key = Spree::ApiKey.create!(name: 'API key 1', server_side: false, key_type: 'publishable', store: store)

    replace_token(token: old_token, key: 'continue-1', api_key_token: other_key.token)

    expect(response).to have_http_status(:forbidden)
    expect(response.body).not_to include(new_token)
  end
end
