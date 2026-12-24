require 'spec_helper'

RSpec.describe Spree::Api::V3::Admin::SellerTransfersController, type: :controller do
  use_record_fixtures

  render_views

  include_context 'API v3 Admin authenticated'

  let(:seller) { Spree::Seller.create!(status: 'approved', terms_accepted_at: Time.current, store: store, name: 'Sparks Audio') }
  let(:order) { spree_orders(:empty).tap { |order| order.update!(seller: seller) } }
  let!(:transfer) do
    Spree::SellerTransfer.create!(
      kind: 'earning',
      provider: 'Spree::PayoutProvider::System',
      seller: seller,
      order: order,
      amount: 42.5,
      currency: 'USD'
    )
  end

  before { request.headers.merge!(headers) }

  describe 'GET #index' do
    it 'lists what a seller earned' do
      get :index, as: :json

      expect(response).to have_http_status(:ok)
      row = json_response['data'].first
      expect(row['id']).to start_with('vtr_')
      expect(row['seller_name']).to eq('Sparks Audio')
      expect(row['order_number']).to eq(order.number)
      expect(row['amount']).to eq('42.50')
      expect(row['kind']).to eq('earning')
    end

    # Filtering through the order reaches the buyer's email and address,
    # which a payouts-only caller may not read.
    it 'ignores filters through the order' do
      get :index, params: { q: { order_email_start: 'zzz' } }, as: :json

      expect(json_response['data'].map { |row| row['id'] }).to eq([transfer.prefixed_id])
    end

    it 'filters by the order id' do
      get :index, params: { q: { order_id_eq: spree_orders(:other_empty).prefixed_id } }, as: :json

      expect(json_response['data']).to be_empty
    end

    it "hides another marketplace's ledger" do
      other_store = spree_stores(:other)
      other_seller = Spree::Seller.create!(name: 'Seller 2', store: other_store)
      Spree::SellerTransfer.create!(
        currency: 'USD',
        amount: 20,
        kind: 'earning',
        provider: 'Spree::PayoutProvider::System',
        seller: other_seller,
        store: other_store,
        order: Spree::Order.create!(email: 'buyer@example.com', store: other_store, seller: other_seller)
      )

      get :index, as: :json

      expect(json_response['data'].map { |row| row['id'] }).to contain_exactly(transfer.prefixed_id)
    end
  end

  describe 'GET #show' do
    it 'returns one transfer' do
      get :show, params: { id: transfer.prefixed_id }, as: :json

      expect(response).to have_http_status(:ok)
      expect(json_response['id']).to eq(transfer.prefixed_id)
    end

    it "404s on another marketplace's transfer" do
      other_store = spree_stores(:other)
      other_seller = Spree::Seller.create!(name: 'Seller 3', store: other_store)
      other = Spree::SellerTransfer.create!(
        currency: 'USD',
        amount: 20,
        kind: 'earning',
        provider: 'Spree::PayoutProvider::System',
        seller: other_seller,
        store: other_store,
        order: Spree::Order.create!(email: 'buyer@example.com', store: other_store, seller: other_seller)
      )

      get :show, params: { id: other.prefixed_id }, as: :json

      expect(response).to have_http_status(:not_found)
    end
  end

  describe 'writes' do
    it 'offers none — a transfer records money that moved' do
      expect { post :create, params: { amount: 5 }, as: :json }.to raise_error(ActionController::UrlGenerationError)
    end
  end
end
