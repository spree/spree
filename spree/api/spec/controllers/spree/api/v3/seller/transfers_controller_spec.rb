require 'spec_helper'

# A seller reads their own earnings and never anyone else's: the isolation is
# the scope, so another seller's row is a 404 rather than a 403.
RSpec.describe Spree::Api::V3::Seller::TransfersController, type: :controller do
  use_record_fixtures

  render_views

  include_context 'API v3 Seller'

  # A role holding only the ledger key, so the catalog entry is what lets
  # these requests through.
  let(:seller_role) do
    Spree::Role.create!(name: 'Seller', resource: seller, permissions: %w[read_seller_earnings])
  end
  let(:token) do
    Spree::Api::V3::TestingSupport.generate_jwt(
      seller_user, audience: Spree::Api::V3::JwtAuthentication::JWT_AUDIENCE_SELLER
    )
  end

  let(:order) { spree_orders(:placed).tap { |order| order.update!(seller: seller) } }
  let!(:mine) do
    Spree::SellerTransfer.create!(
      currency: 'USD',
      kind: 'earning',
      provider: 'Spree::PayoutProvider::System',
      status: 'completed',
      seller: seller,
      order: order,
      amount: 42
    )
  end
  let(:other_seller) { spree_sellers(:northwind) }
  let!(:theirs) do
    Spree::SellerTransfer.create!(
      currency: 'USD',
      amount: 20,
      kind: 'earning',
      provider: 'Spree::PayoutProvider::System',
      seller: other_seller,
      order: spree_orders(:other_placed).tap { |order| order.update!(seller: other_seller) }
    )
  end

  before do
    request.headers['Authorization'] = "Bearer #{token}"
    request.headers['X-Spree-Seller-Id'] = seller.prefixed_id
  end

  describe 'GET #index' do
    it "lists this seller's earnings and nobody else's" do
      get :index, as: :json

      expect(response).to have_http_status(:ok)
      row = json_response['data'].first
      expect(json_response['data'].map { |transfer| transfer['id'] }).to contain_exactly(mine.prefixed_id)
      expect(row['amount']).to eq('42.00')
      expect(row['order_number']).to eq(order.number)
      expect(row['order_id']).to eq(order.prefixed_id)
      expect(row).not_to have_key('metadata')
      expect(row).not_to have_key('refund_id')
      expect(row).not_to have_key('seller_name')
    end

    it 'filters to one order' do
      other_order = spree_orders(:third_placed).tap { |order| order.update!(seller: seller) }
      Spree::SellerTransfer.create!(
        currency: 'USD',
        amount: 20,
        kind: 'earning',
        provider: 'Spree::PayoutProvider::System',
        seller: seller,
        order: other_order
      )

      get :index, params: { q: { order_id_eq: other_order.prefixed_id } }, as: :json

      expect(json_response['data'].map { |transfer| transfer['order_id'] }).to eq([other_order.prefixed_id])
    end

    it 'filters to the earnings one settlement covers' do
      payout = Spree::SellerPayout.create!(currency: 'USD', amount: 20, provider: 'Spree::PayoutProvider::System', seller: seller)
      settled = Spree::SellerTransfer.create!(
        currency: 'USD',
        amount: 20,
        kind: 'earning',
        provider: 'Spree::PayoutProvider::System',
        status: 'completed',
        seller: seller,
        payout: payout,
        order: spree_orders(:third_placed).tap { |order| order.update!(seller: seller) }
      )

      get :index, params: { q: { payout_id_eq: payout.prefixed_id } }, as: :json

      expect(json_response['data'].map { |transfer| transfer['id'] }).to eq([settled.prefixed_id])
    end

    context 'without the ledger key' do
      let(:seller_role) do
        Spree::Role.create!(name: 'Seller', resource: seller, permissions: %w[write_orders write_seller_profile])
      end

      it 'is refused' do
        get :index, as: :json

        expect(response).to have_http_status(:forbidden)
      end
    end
  end

  describe 'GET #show' do
    it 'renders one of their own' do
      get :show, params: { id: mine.prefixed_id }, as: :json

      expect(response).to have_http_status(:ok)
      expect(json_response['id']).to eq(mine.prefixed_id)
      expect(json_response['status']).to eq('completed')
    end

    it "404s on another seller's" do
      get :show, params: { id: theirs.prefixed_id }, as: :json

      expect(response).to have_http_status(:not_found)
    end
  end
end
