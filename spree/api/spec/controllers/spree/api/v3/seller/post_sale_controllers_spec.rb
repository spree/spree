require 'spec_helper'

RSpec.shared_examples "a list across the seller's orders" do
  use_record_fixtures

  render_views

  include_context 'API v3 Seller'

  let(:seller_role) { Spree::Role.create!(name: 'Packer', resource: seller, permissions: %w[read_orders]) }
  let!(:mine) { open_on(:shipped, seller) }
  let!(:theirs) { open_on(:other_shipped, spree_sellers(:northwind)) }

  def open_on(name, owner)
    order = spree_orders(name).tap { |record| record.update!(seller: owner) }
    open_record(order)
  end

  def listed_ids
    json_response['data'].pluck('id')
  end

  before do
    request.headers['Authorization'] = "Bearer #{seller_jwt_token}"
    request.headers['X-Spree-Seller-Id'] = seller.prefixed_id
  end

  it "lists what is open on the seller's orders, never another seller's" do
    get :index, as: :json

    expect(response).to have_http_status(:ok)
    expect(listed_ids).to eq([mine.prefixed_id])
    expect(json_response['data'].first).to include('order_id' => mine.order.prefixed_id, 'order_number' => mine.order.number)
  end

  # A lookup repeated per record fails the example, which one record cannot show.
  it 'lists several without a query for each' do
    theirs.order.update!(seller: seller)

    get :index, as: :json

    expect(listed_ids).to contain_exactly(mine.prefixed_id, theirs.prefixed_id)
  end

  it 'filters by status' do
    get :index, params: { q: { status_eq: 'canceled' } }, as: :json

    expect(listed_ids).to be_empty
  end

  # A filter must not answer a question the response refuses to.
  it "gives nothing away about the buyer's email through a filter" do
    get :index, params: { q: { order_email_eq: 'nobody@example.com' } }, as: :json
    unmatched = [response.status, json_response['data']&.pluck('id')]
    get :index, params: { q: { order_email_eq: mine.order.email } }, as: :json

    expect([response.status, json_response['data']&.pluck('id')]).to eq(unmatched)
  end

  it 'refuses a teammate who may not read orders' do
    seller_role.update!(permissions: %w[read_products])

    get :index, as: :json

    expect(response).to have_http_status(:forbidden)
  end
end

RSpec.describe Spree::Api::V3::Seller::ReturnsController, type: :controller do
  it_behaves_like "a list across the seller's orders" do
    def open_record(order)
      Spree::Returns::Create.call(order: order, items: [{ fulfillment_item: order.fulfillment_items.first, quantity: 1 }]).value
    end
  end
end

RSpec.describe Spree::Api::V3::Seller::ExchangesController, type: :controller do
  it_behaves_like "a list across the seller's orders" do
    def open_record(order)
      replacement = create_variant(product: spree_products(:shirt), sku: "SWAP-#{order.id}", seller: order.seller)
      Spree::Exchanges::Create.call(
        order: order, items: [{ fulfillment_item: order.fulfillment_items.first, new_variant: replacement, quantity: 1 }]
      ).value
    end
  end
end

RSpec.describe Spree::Api::V3::Seller::ClaimsController, type: :controller do
  it_behaves_like "a list across the seller's orders" do
    def open_record(order)
      Spree::Claims::Create.call(order: order, items: [{ line_item: order.line_items.first, quantity: 1 }]).value
    end
  end
end
