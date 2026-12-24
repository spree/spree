require 'spec_helper'

RSpec.describe Spree::Api::V3::Admin::Sellers::BalancesController, type: :controller do
  use_record_fixtures

  render_views

  include_context 'API v3 Admin authenticated'

  let(:seller) { spree_sellers(:northwind) }

  before { request.headers.merge!(headers) }

  describe 'GET #index' do
    it "answers the seller's position per currency" do
      Spree::SellerTransfer.create!(
        currency: 'USD',
        kind: 'earning',
        provider: 'Spree::PayoutProvider::System',
        status: 'completed',
        seller: seller,
        amount: 25,
        order: spree_orders(:placed).tap { |order| order.update!(seller: seller) }
      )
      # A settlement claims the earnings it covers; one claiming none is not
      # something the sweep can produce.
      settled = Spree::SellerPayout.create!(
        currency: 'USD',
        provider: 'Spree::PayoutProvider::System',
        status: 'completed',
        seller: seller,
        amount: 15
      )
      Spree::SellerTransfer.create!(
        currency: 'USD',
        kind: 'earning',
        provider: 'Spree::PayoutProvider::System',
        status: 'completed',
        seller: seller,
        amount: 15,
        payout: settled,
        order: spree_orders(:other_placed).tap { |order| order.update!(seller: seller) }
      )

      get :index, params: { seller_id: seller.prefixed_id }, as: :json

      expect(response).to have_http_status(:ok)
      row = json_response['data'].first
      expect(row).to include('seller_id' => seller.prefixed_id, 'currency' => 'USD',
                             'balance' => '25.00')
    end

    it 'names the provider that pays the seller' do
      get :index, params: { seller_id: seller.prefixed_id }, as: :json

      expect(json_response.dig('meta', 'payout_provider')).to include('id' => 'system', 'sends_payouts' => false)
    end

    context 'with a role that may settle payouts but not read settings' do
      include_context 'API v3 Admin with custom permissions'

      let(:custom_permissions) { %w[read_sellers read_payouts write_payouts] }

      it 'still names the provider' do
        get :index, params: { seller_id: seller.prefixed_id }, as: :json

        expect(response).to have_http_status(:ok)
        expect(json_response.dig('meta', 'payout_provider', 'id')).to eq('system')
      end
    end

    it "404s on another marketplace's seller" do
      other = Spree::Seller.create!(name: 'Seller 1', store: spree_stores(:other))

      get :index, params: { seller_id: other.prefixed_id }, as: :json

      expect(response).to have_http_status(:not_found)
    end

    context 'with a role that may read sellers but not the ledger' do
      include_context 'API v3 Admin with custom permissions'

      let(:custom_permissions) { %w[read_sellers] }

      it 'is refused' do
        get :index, params: { seller_id: seller.prefixed_id }, as: :json

        expect(response).to have_http_status(:forbidden)
      end
    end
  end
end
