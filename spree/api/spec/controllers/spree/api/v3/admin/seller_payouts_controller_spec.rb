require 'spec_helper'

RSpec.describe Spree::Api::V3::Admin::SellerPayoutsController, type: :controller do
  use_record_fixtures

  render_views

  include_context 'API v3 Admin authenticated'

  let(:seller) { Spree::Seller.create!(status: 'approved', terms_accepted_at: Time.current, store: store, name: 'Sparks Audio') }
  let!(:payout) do
    Spree::SellerPayout.create!(
      provider: 'Spree::PayoutProvider::System',
      seller: seller,
      amount: 120,
      currency: 'USD'
    )
  end

  before { request.headers.merge!(headers) }

  describe 'filtering through the seller' do
    let(:headers) { { 'x-spree-api-key' => create_api_key(name: 'Scoped key', store: store, scopes: scopes).plaintext_token } }
    let!(:other_payout) do
      Spree::SellerPayout.create!(provider: 'Spree::PayoutProvider::System', seller: spree_sellers(:northwind), amount: 10, currency: 'USD')
    end
    let(:ids) { json_response['data'].pluck('id') }

    before do
      seller.update_column(:contact_email, 'alice@example.com')
      other_payout.seller.update_column(:contact_email, 'bob@example.com')
    end

    context 'with a key that may read payouts but not sellers' do
      let(:scopes) { %w[read_payouts] }

      it "ignores a condition on the seller's contact email" do
        get :index, params: { q: { seller_contact_email_start: 'a' } }, as: :json

        expect(response).to have_http_status(:ok)
        expect(ids).to contain_exactly(payout.prefixed_id, other_payout.prefixed_id)
      end
    end

    context 'with a key that may read payouts and sellers' do
      let(:scopes) { %w[read_payouts read_sellers] }

      it 'applies the condition' do
        get :index, params: { q: { seller_contact_email_start: 'a' } }, as: :json

        expect(ids).to contain_exactly(payout.prefixed_id)
      end
    end
  end

  describe 'GET #index' do
    it 'lists what a seller is owed' do
      get :index, as: :json

      expect(response).to have_http_status(:ok)
      row = json_response['data'].first
      expect(row['id']).to start_with('vpo_')
      expect(row['seller_name']).to eq('Sparks Audio')
      expect(row['amount']).to eq('120.00')
      expect(row['status']).to eq('pending')
      expect(row['provider']).to eq('system')
    end

    it 'filters by the provider shorthand' do
      get :index, params: { q: { provider_eq: 'system' } }, as: :json
      expect(json_response['data'].map { |row| row['id'] }).to contain_exactly(payout.prefixed_id)

      get :index, params: { q: { provider_eq: 'stripe' } }, as: :json
      expect(json_response['data']).to be_empty
    end

    it "hides another marketplace's settlements" do
      Spree::SellerPayout.create!(
        currency: 'USD',
        amount: 20,
        provider: 'Spree::PayoutProvider::System',
        seller: Spree::Seller.create!(name: 'Seller 2', store: spree_stores(:other)),
        store: spree_stores(:other)
      )

      get :index, as: :json

      expect(json_response['data'].map { |row| row['id'] }).to contain_exactly(payout.prefixed_id)
    end

    it 'counts the earnings a settlement covers' do
      create_seller_transfer(
        order: spree_orders(:empty),
        amount: 20,
        status: 'completed',
        seller: seller,
        payout: payout
      )
      create_seller_transfer(
        order: spree_orders(:other_empty),
        amount: 20,
        status: 'completed',
        seller: seller,
        payout: payout
      )

      get :index, as: :json

      expect(json_response['data'].first['transfers_count']).to eq(2)
    end
  end

  describe 'PATCH #complete' do
    it 'records that the money landed' do
      patch :complete, params: { id: payout.prefixed_id, reference: 'BACS-9912' }, as: :json

      expect(response).to have_http_status(:ok)
      expect(json_response['status']).to eq('completed')
      expect(payout.reload.reference).to eq('BACS-9912')
    end

    it "404s on another marketplace's settlement" do
      other = Spree::SellerPayout.create!(
        currency: 'USD',
        amount: 20,
        provider: 'Spree::PayoutProvider::System',
        seller: Spree::Seller.create!(name: 'Seller 3', store: spree_stores(:other)),
        store: spree_stores(:other)
      )

      patch :complete, params: { id: other.prefixed_id }, as: :json

      expect(response).to have_http_status(:not_found)
    end

    it 'still reports how many earnings the settlement covers' do
      create_seller_transfer(
        order: spree_orders(:empty),
        amount: 20,
        status: 'completed',
        seller: seller,
        payout: payout
      )
      create_seller_transfer(
        order: spree_orders(:other_empty),
        amount: 20,
        status: 'completed',
        seller: seller,
        payout: payout
      )

      patch :complete, params: { id: payout.prefixed_id }, as: :json

      expect(json_response['transfers_count']).to eq(2)
    end

    # The page-wide count belongs to the listing, and building it runs the
    # whole paginated index query. Doing that to serialize one record is waste
    # on every call, and answers from a page this settlement need not be on.
    it 'does not run the listing query to serialize one settlement' do
      expect(controller).not_to receive(:collection)

      patch :complete, params: { id: payout.prefixed_id }, as: :json

      expect(response).to have_http_status(:ok)
    end
  end

  describe 'writes' do
    it 'offers no create — a settlement is produced by the sweep' do
      expect { post :create, params: { amount: 5 }, as: :json }.to raise_error(ActionController::UrlGenerationError)
    end
  end
end
