require 'spec_helper'

RSpec.describe 'Store email confirmations', type: :request do
  include_context 'API v3 Store'

  let(:headers) { { 'X-Spree-Api-Key' => api_key.token } }

  describe 'limits' do
    let(:counters) { Hash.new(0) }
    let(:per_address) { Spree::Api::Config[:rate_limit_email_confirmation_per_address] }
    let(:key) { create_api_key(name: 'API key 1', key_type: 'publishable', server_side: true, store: store) }

    # The test cache is a null store, so count in memory instead.
    before { allow(Rails.cache).to receive(:increment) { |cache_key, amount, **| counters[cache_key] += amount } }

    def ask_again(email, buyer_ip:)
      post '/api/v3/store/email_confirmations', params: { email: email },
                                                headers: { 'X-Spree-Api-Key' => key.token, 'X-Spree-Buyer-IP' => buyer_ip }, as: :json
      response
    end

    it 'limits each visitor, for asking and for confirming' do
      Spree::Api::Config[:rate_limit_email_confirmation].times do |index|
        expect(ask_again("buyer#{index}@example.com", buyer_ip: '203.0.113.7')).to have_http_status(:accepted)
      end

      expect(ask_again('buyer@example.com', buyer_ip: '203.0.113.7')).to have_http_status(:too_many_requests)
      patch '/api/v3/store/email_confirmations/guess', headers: { 'X-Spree-Api-Key' => key.token, 'X-Spree-Buyer-IP' => '203.0.113.7' }
      expect(response).to have_http_status(:too_many_requests)
    end

    it 'limits the emails to one address across visitors, with an account or not' do
      customer = create_customer(email: 'customer1@example.com')

      [customer.email, 'nobody@example.com'].each do |email|
        per_address.times { |index| expect(ask_again(email, buyer_ip: "203.0.113.#{index}")).to have_http_status(:accepted) }
        [email.upcase, "\u00a0#{email}"].each_with_index do |spelling, index|
          expect(ask_again(spelling, buyer_ip: "198.51.100.#{index}")).to have_http_status(:too_many_requests)
          expect(response.headers['Retry-After']).to eq('3600')
        end
      end
    end
  end

  # Someone signs up with an address they don't own and registers a company.
  describe 'an account created with an address its owner never used' do
    let(:victim_email) { 'buyer@bigcorp.example' }
    let(:squatter) { create_customer(email: 'squatter@example.com', password: 'password123') }

    it 'cannot confirm the address with a reset link sent to its earlier one' do
      reset_token = squatter.generate_token_for(:password_reset)
      squatter.update!(email: victim_email)

      patch "/api/v3/store/password_resets/#{reset_token}", params: { password: 'password456', password_confirmation: 'password456' },
                                                            headers: headers, as: :json

      expect(response).to have_http_status(:unprocessable_content)
      expect(squatter.reload).not_to be_email_confirmed
    end

    it 'goes to the owner when they reset the password, which confirms the address' do
      squatter.update!(email: victim_email)

      patch "/api/v3/store/password_resets/#{squatter.generate_token_for(:password_reset)}",
            params: { password: 'owners-password', password_confirmation: 'owners-password' }, headers: headers, as: :json

      expect(response).to have_http_status(:ok)
      expect(response.parsed_body['user']['email_confirmed']).to be(true)
      expect(squatter.reload).to be_email_confirmed
      expect(squatter.authenticate('password123')).to be(false)
    end
  end
end
