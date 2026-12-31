require 'spec_helper'

RSpec.describe Spree::Api::V3::Seller::Dashboard::CountersController, type: :controller do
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

  describe 'GET #index' do
    def counted
      get :index, as: :json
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

    get :index, as: :json

    expect(response).to have_http_status(:forbidden)
  end
end
