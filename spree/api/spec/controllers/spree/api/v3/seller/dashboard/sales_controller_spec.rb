require 'spec_helper'

RSpec.describe Spree::Api::V3::Seller::Dashboard::SalesController, type: :controller do
  use_record_fixtures

  render_views

  include_context 'API v3 Seller'

  let(:seller_role) { Spree::Role.create!(name: 'Packer', resource: seller, permissions: %w[read_dashboard read_orders]) }
  let(:other_seller) { spree_sellers(:northwind) }

  before do
    request.headers['Authorization'] = "Bearer #{seller_jwt_token}"
    request.headers['X-Spree-Seller-Id'] = seller.prefixed_id
  end

  def sell(name, owner, completed_at: 2.days.ago)
    spree_orders(name).tap { |order| order.update!(seller: owner, completed_at: completed_at) }
  end

  describe 'GET #show' do
    let!(:mine) { sell(:shipped, seller) }

    before { sell(:other_shipped, other_seller) }

    it "answers from the seller's own orders, never another seller's" do
      get :show, params: { since: 6.days.ago.to_date.iso8601, until: Date.current.iso8601 }, as: :json

      expect(response).to have_http_status(:ok)
      totals = json_response['totals']
      expect(totals.keys).to eq(%w[total_sales orders average_order_value units_sold customers])
      expect(totals['orders']['value']).to eq(1)
      expect(totals['total_sales']['value'].to_d).to eq(mine.total)
      expect(totals['units_sold']['value']).to eq(mine.line_items.sum(:quantity))
      expect(json_response['rows'].size).to eq(7)
      expect(json_response['rows'].sum { |row| row['metrics']['orders']['value'] }).to eq(1)
    end

    it 'compares with the period before' do
      sell(:placed, seller, completed_at: 9.days.ago)

      get :show, params: { since: 6.days.ago.to_date.iso8601, until: Date.current.iso8601 }, as: :json

      expect(json_response['totals']['orders']).to include('value' => 1, 'previous' => 1, 'growth' => '0')
    end

    it 'refuses a period or a currency it cannot report' do
      get :show, params: { since: 'yesterday-ish' }, as: :json
      expect(response).to have_http_status(:unprocessable_content)

      get :show, params: { currency: 'XXX' }, as: :json
      expect(response).to have_http_status(:unprocessable_content)
    end
  end

  it 'refuses a teammate who may not read orders' do
    seller_role.update!(permissions: %w[read_dashboard])

    get :show, as: :json

    expect(response).to have_http_status(:forbidden)
  end
end
