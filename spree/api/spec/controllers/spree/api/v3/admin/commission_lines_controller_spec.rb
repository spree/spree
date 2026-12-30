require 'spec_helper'

RSpec.describe Spree::Api::V3::Admin::CommissionLinesController, type: :controller do
  use_record_fixtures

  render_views

  include_context 'API v3 Admin authenticated'

  let(:seller) { Spree::Seller.create!(status: 'approved', terms_accepted_at: Time.current, store: store, name: 'Sparks Audio') }
  let(:order) { spree_orders(:empty) }
  let(:line_item) { Spree::LineItem.create!(variant: spree_variants(:shirt), quantity: 1, price: 10, order: order) }
  let(:commission_rate) do
    Spree::CommissionRate.create!(
      kind: 'percentage',
      value: 10,
      store: store,
      name: 'Standard commission'
    )
  end
  let!(:commission_line) do
    Spree::CommissionLine.create!(
      order: order, seller: seller, line_item: line_item, commission_rate: commission_rate,
      kind: 'percentage', rate: 10, amount: 10, tax_amount: 2.1, total: 12.1, currency: 'USD'
    )
  end

  let(:other_store_line) do
    other_store = spree_stores(:other)
    Spree::CommissionLine.create!(
      order: Spree::Order.create!(email: 'buyer@example.com', store: other_store),
      seller: Spree::Seller.create!(name: 'Elsewhere Audio', store: other_store),
      line_item: spree_line_items(:unpacked),
      kind: 'percentage', rate: 10, amount: 10, total: 10, currency: 'USD'
    )
  end

  before { request.headers.merge!(headers) }

  describe 'GET #index' do
    it 'lists what the marketplace earned' do
      get :index, as: :json

      expect(response).to have_http_status(:ok)
      row = json_response['data'].first
      expect(row['id']).to start_with('cline_')
      expect(row['seller_name']).to eq('Sparks Audio')
      expect(row).not_to have_key('commission_rate')
    end

    it 'expands the rate that applied' do
      get :index, params: { expand: 'commission_rate' }, as: :json

      expect(response).to have_http_status(:ok)
      row = json_response['data'].first
      expect(row['commission_rate']['name']).to eq('Standard commission')
      expect(row['amount']).to eq('10.00')
      expect(row['tax_amount']).to eq('2.10')
      expect(row['total']).to eq('12.10')
    end

    # The order page lists an order's commission by its id; filtering through
    # the order itself would reach the buyer, which a commissions-only caller
    # may not read.
    it 'filters by the order id but not through the order' do
      get :index, params: { q: { order_id_eq: order.prefixed_id, order_email_start: 'zzz' } }, as: :json

      expect(json_response['data'].map { |row| row['id'] }).to eq([commission_line.prefixed_id])

      get :index, params: { q: { order_id_eq: spree_orders(:other_empty).prefixed_id } }, as: :json

      expect(json_response['data']).to be_empty
    end

    it "hides another marketplace's commission" do
      other_store_line

      get :index, as: :json

      expect(json_response['data'].pluck('id')).not_to include(other_store_line.prefixed_id)
    end
  end

  describe 'GET #show' do
    it 'refuses a line from another store' do
      get :show, params: { id: other_store_line.prefixed_id }, as: :json

      expect(response).to have_http_status(:not_found)
    end
  end

  # A commission line records something that already happened; correcting one
  # is a reversal, not an edit.
  it 'exposes no write route' do
    expect { patch :update, params: { id: commission_line.prefixed_id }, as: :json }.
      to raise_error(ActionController::UrlGenerationError)
  end
end
