require 'spec_helper'

RSpec.describe Spree::Api::V3::Seller::DashboardController, type: :controller do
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

  describe 'GET #sales' do
    let!(:mine) { sell(:shipped, seller) }

    before { sell(:other_shipped, other_seller) }

    it "answers from the seller's own orders, never another seller's" do
      get :sales, params: { since: 6.days.ago.to_date.iso8601, until: Date.current.iso8601 }, as: :json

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

      get :sales, params: { since: 6.days.ago.to_date.iso8601, until: Date.current.iso8601 }, as: :json

      expect(json_response['totals']['orders']).to include('value' => 1, 'previous' => 1, 'growth' => '0')
    end

    it 'refuses a period or a currency it cannot report' do
      get :sales, params: { since: 'yesterday-ish' }, as: :json
      expect(response).to have_http_status(:unprocessable_content)

      get :sales, params: { currency: 'XXX' }, as: :json
      expect(response).to have_http_status(:unprocessable_content)
    end
  end

  describe 'GET #counters' do
    def counted
      get :counters, as: :json
      json_response['counters'].to_h { |counter| [counter['key'], counter['value']] }
    end

    it "counts what is waiting on this seller, never another seller's orders" do
      [[:shipped, seller], [:other_shipped, other_seller]].each do |name, owner|
        order = sell(name, owner)
        order.update_columns(payment_status: 'paid')
        Spree::Returns::Create.call(order: order, items: [{ fulfillment_item: order.fulfillment_items.first, quantity: 1 }])
      end
      sell(:placed, seller).update_columns(fulfillment_status: 'unfulfilled', payment_status: 'none')
      sell(:other_placed, other_seller).update_columns(fulfillment_status: 'unfulfilled')

      expect(counted).to eq(
        'orders_to_fulfill' => 1, 'orders_missing_invoice' => 1, 'open_returns' => 1, 'open_exchanges' => 0, 'open_claims' => 0
      )
    end
  end

  it 'refuses a teammate who may not read orders' do
    seller_role.update!(permissions: %w[read_dashboard])

    %i[sales counters].each do |action|
      get action, as: :json
      expect(response).to have_http_status(:forbidden)
    end
  end
end
