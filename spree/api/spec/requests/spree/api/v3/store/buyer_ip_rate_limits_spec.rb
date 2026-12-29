require 'spec_helper'

# A storefront that calls the Store API from its own server sends every
# shopper's request from one address. These cover the sign-in limit, the one
# a single shopper could otherwise use to lock out the whole shop.
RSpec.describe 'Store API rate limits by buyer IP', type: :request do
  include_context 'API v3 Store'

  let(:customer) do
    create_customer(email: 'customer1@example.com', password: 'password123', password_confirmation: 'password123')
  end
  let(:login_limit) { Spree::Api::Config[:rate_limit_login] }
  let(:counters) { Hash.new(0) }

  # The test cache is a null store, so count in memory instead.
  before do
    allow(Rails.cache).to receive(:increment) { |cache_key, amount, **| counters[cache_key] += amount }
  end

  def failed_login(key, buyer_ip: nil)
    headers = { 'X-Spree-Api-Key' => key.token }
    headers['X-Spree-Buyer-IP'] = buyer_ip if buyer_ip
    post '/api/v3/store/auth/login', params: { email: customer.email, password: 'wrong' }, headers: headers, as: :json
    response
  end

  context 'with a server-side key' do
    let(:key) { create_api_key(name: 'API key 1', key_type: 'publishable', server_side: true, store: store) }

    it 'limits each buyer separately' do
      login_limit.times { expect(failed_login(key, buyer_ip: '203.0.113.7')).to have_http_status(:unauthorized) }

      expect(failed_login(key, buyer_ip: '203.0.113.7')).to have_http_status(:too_many_requests)
      expect(failed_login(key, buyer_ip: '198.51.100.1')).to have_http_status(:unauthorized)
    end

    it 'caps the key across every buyer address' do
      counters["rate-limit:spree/api/v3/store/auth:login-server-key:#{key.id}"] = Spree::Api::Config[:rate_limit_per_key]

      expect(failed_login(key, buyer_ip: '198.51.100.1')).to have_http_status(:too_many_requests)
      expect(response.headers['X-RateLimit-Limit']).to eq(Spree::Api::Config[:rate_limit_per_key].to_s)
    end

    it 'caps guessing discount and gift card codes across every buyer address' do
      %w[discount_codes gift_cards].each do |resource|
        headers = { 'X-Spree-Api-Key' => key.token, 'X-Spree-Buyer-IP' => '198.51.100.1' }
        path = "/api/v3/store/carts/cart_missing/#{resource}"

        post path, params: { code: 'GUESS' }, headers: headers, as: :json
        expect(response).not_to have_http_status(:too_many_requests)

        counters["rate-limit:spree/api/v3/store/carts/#{resource}:#{resource.singularize}-server-key:#{key.id}"] = Spree::Api::Config[:rate_limit_per_key]
        post path, params: { code: 'GUESS' }, headers: headers, as: :json
        expect(response).to have_http_status(:too_many_requests)
      end
    end

    it 'caps guessing a full list of discount codes across every buyer address' do
      headers = { 'X-Spree-Api-Key' => key.token, 'X-Spree-Buyer-IP' => '198.51.100.1' }
      counters["rate-limit:spree/api/v3/store/carts/discount_codes:discount_code-server-key:#{key.id}"] = Spree::Api::Config[:rate_limit_per_key]

      patch '/api/v3/store/carts/cart_missing', params: { email: 'buyer@example.com' }, headers: headers, as: :json
      expect(response).not_to have_http_status(:too_many_requests)

      patch '/api/v3/store/carts/cart_missing', params: { discount_codes: ['GUESS'] }, headers: headers, as: :json
      expect(response).to have_http_status(:too_many_requests)
    end

    it 'counts every code in a list against the API-wide and the discount code budgets' do
      headers = { 'X-Spree-Api-Key' => key.token, 'X-Spree-Buyer-IP' => '198.51.100.1' }

      patch '/api/v3/store/carts/cart_missing', params: { discount_codes: %w[ONE TWO three one] }, headers: headers, as: :json

      expect(counters["rate-limit:spree/api/v3/store/carts/discount_codes:discount_code-server-key:#{key.id}"]).to eq(3)
      expect(counters["rate-limit:api_v3:#{key.token}:198.51.100.1"]).to eq(3)
    end

    it 'caps data requests across every buyer address' do
      headers = { 'X-Spree-Api-Key' => key.token, 'X-Spree-Buyer-IP' => '198.51.100.1', 'Authorization' => "Bearer #{jwt_token}" }
      counters["rate-limit:spree/api/v3/store/customer/data_requests:data_request-server-key:#{key.id}"] = Spree::Api::Config[:rate_limit_per_key]

      post '/api/v3/store/customers/me/data_requests', headers: headers, as: :json

      expect(response).to have_http_status(:too_many_requests)
    end

    it 'limits company registration per buyer, and caps it across every buyer address' do
      stub_store_preferences(store, company_registration: true)
      headers = { 'X-Spree-Api-Key' => key.token, 'X-Spree-Buyer-IP' => '203.0.113.7', 'Authorization' => "Bearer #{jwt_token}" }
      register = lambda do |buyer_ip|
        post '/api/v3/store/companies', params: { name: '' }, headers: headers.merge('X-Spree-Buyer-IP' => buyer_ip), as: :json
        response
      end

      Spree::Api::Config[:rate_limit_register].times { expect(register.call('203.0.113.7')).to have_http_status(:unprocessable_content) }
      expect(register.call('203.0.113.7')).to have_http_status(:too_many_requests)
      expect(register.call('198.51.100.1')).to have_http_status(:unprocessable_content)

      counters["rate-limit:spree/api/v3/store/companies:register-server-key:#{key.id}"] = Spree::Api::Config[:rate_limit_per_key]
      expect(register.call('198.51.100.2')).to have_http_status(:too_many_requests)
    end

    it 'reports the password reset limit, not the general one, when it is reached' do
      headers = { 'X-Spree-Api-Key' => key.token, 'X-Spree-Buyer-IP' => '198.51.100.1' }
      (Spree::Api::Config[:rate_limit_password_reset] + 1).times do
        post '/api/v3/store/password_resets', params: { email: customer.email }, headers: headers, as: :json
      end

      expect(response).to have_http_status(:too_many_requests)
      expect(response.headers['X-RateLimit-Limit']).to eq(Spree::Api::Config[:rate_limit_password_reset].to_s)
    end

    it 'leaves the cap alone for its own requests that name no buyer' do
      failed_login(key)

      expect(counters.keys.grep(/login-server-key/)).to be_empty
    end

    it 'limits registering through a company invitation, but not accepting one signed in' do
      headers = { 'X-Spree-Api-Key' => key.token, 'X-Spree-Buyer-IP' => '198.51.100.1' }
      path = '/api/v3/store/company_invitations/unknown/accept'

      Spree::Api::Config[:rate_limit_register].times { post path, headers: headers, as: :json }
      expect(response).to have_http_status(:not_found)

      post path, headers: headers, as: :json
      expect(response).to have_http_status(:too_many_requests)
      expect(counters.keys.grep(/register-server-key/)).to be_present

      post path, headers: headers.merge('Authorization' => "Bearer #{jwt_token}"), as: :json
      expect(response).to have_http_status(:not_found)
    end

    it 'records the buyer address on the refresh token' do
      post '/api/v3/store/auth/login',
           params: { email: customer.email, password: 'password123' },
           headers: { 'X-Spree-Api-Key' => key.token, 'X-Spree-Buyer-IP' => '203.0.113.7' },
           as: :json

      expect(response).to have_http_status(:ok)
      expect(Spree::RefreshToken.where(user: customer).last.ip_address).to eq('203.0.113.7')
    end

    it 'refuses a malformed buyer address without trying the password' do
      response = failed_login(key, buyer_ip: '203.0.113.7, 10.0.0.1')

      expect(response).to have_http_status(:bad_request)
      expect(response.parsed_body.dig('error', 'code')).to eq('invalid_request')
      expect(counters.keys.grep(/:login:/)).to be_empty
    end
  end

  context 'with a key that is not server-side' do
    let(:key) { api_key }

    it 'ignores the header, so every buyer shares the connection address' do
      login_limit.times { failed_login(key, buyer_ip: '203.0.113.7') }

      expect(failed_login(key, buyer_ip: '198.51.100.1')).to have_http_status(:too_many_requests)
    end

    it 'is not capped across buyer addresses' do
      failed_login(key, buyer_ip: '203.0.113.7')

      expect(counters.keys.grep(/login-server-key/)).to be_empty
    end

    it 'records the connection address on the refresh token' do
      post '/api/v3/store/auth/login',
           params: { email: customer.email, password: 'password123' },
           headers: { 'X-Spree-Api-Key' => key.token, 'X-Spree-Buyer-IP' => '203.0.113.7' },
           as: :json

      expect(Spree::RefreshToken.where(user: customer).last.ip_address).to eq('127.0.0.1')
    end
  end
end
