require 'spec_helper'

RSpec.describe Spree::Api::V3::Seller::BalancesController, type: :controller do
  use_record_fixtures

  render_views

  include_context 'API v3 Seller'

  let(:seller_role) do
    Spree::Role.create!(name: 'Seller', resource: seller, permissions: %w[read_seller_earnings])
  end
  let(:token) do
    Spree::Api::V3::TestingSupport.generate_jwt(
      seller_user, audience: Spree::Api::V3::JwtAuthentication::JWT_AUDIENCE_SELLER
    )
  end

  before do
    request.headers['Authorization'] = "Bearer #{token}"
    request.headers['X-Spree-Seller-Id'] = seller.prefixed_id
  end

  def earn(amount, currency: 'USD', status: 'completed')
    Spree::SellerTransfer.create!(
      seller: seller, store: store, currency: currency, amount: amount, status: status, kind: 'earning',
      provider: 'Spree::PayoutProvider::System',
      order: Spree::Order.create!(
        email: 'buyer@example.com', store: store, seller: seller, currency: currency, status: 'placed', completed_at: Time.current
      )
    )
  end

  describe 'GET #index' do
    it 'answers one position per currency' do
      earn(25)
      earn(10, status: 'pending')
      earn(30, currency: 'EUR')
      # A settlement claims the earnings it covers; one claiming none is not
      # something the sweep can produce.
      settled = Spree::SellerPayout.create!(
        currency: 'USD',
        provider: 'Spree::PayoutProvider::System',
        status: 'completed',
        seller: seller,
        amount: 15
      )
      earn(15).update!(payout: settled)
      # Another seller's ledger must not bleed in.
      Spree::SellerTransfer.create!(
        order: spree_orders(:empty),
        currency: 'USD',
        kind: 'earning',
        provider: 'Spree::PayoutProvider::System',
        status: 'completed',
        seller: spree_sellers(:northwind),
        amount: 999
      )

      get :index, as: :json

      expect(response).to have_http_status(:ok)
      usd = json_response['data'].find { |row| row['currency'] == 'USD' }
      expect(json_response['data'].map { |row| row['currency'] }).to eq(%w[EUR USD])
      expect(usd).to include('earned' => '40.00', 'paid' => '15.00', 'balance' => '25.00', 'pending' => '10.00')
      expect(usd).not_to have_key('id')
    end

    it 'is empty before the first sale' do
      get :index, as: :json

      expect(json_response['data']).to eq([])
    end

    context 'without the ledger key' do
      let(:seller_role) do
        Spree::Role.create!(name: 'Seller', resource: seller, permissions: %w[write_seller_profile])
      end

      it 'is refused' do
        get :index, as: :json

        expect(response).to have_http_status(:forbidden)
      end
    end
  end
end
