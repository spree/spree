require 'spec_helper'

RSpec.describe Spree::Api::V3::Admin::SellerRoles::UnlinkedSellersController, type: :controller do
  use_record_fixtures

  render_views

  include_context 'API v3 Admin authenticated'

  let(:owner) { Spree::SellerRole.owner_for(store) }

  before { request.headers.merge!(headers) }

  it 'names each unlinked seller and what its owner would gain' do
    seller = Spree::Seller.create!(store: store, name: 'Northwind')
    Spree::Role.create!(resource: seller, name: 'admin', mutable: false, permissions: %w[read_orders write_seller_profile])

    get :index, params: { seller_role_id: owner.prefixed_id }, as: :json

    expect(response).to have_http_status(:ok)
    row = json_response['data'].sole
    expect(row).to include('id' => seller.prefixed_id, 'name' => 'Northwind')
    expect(row['gained_permissions']).to include('write_orders')
    expect(row['gained_permissions']).not_to include('read_orders')
  end

  it 'answers 404 for another store’s role' do
    other = Spree::SellerRole.owner_for(spree_stores(:other))

    get :index, params: { seller_role_id: other.prefixed_id }, as: :json

    expect(response).to have_http_status(:not_found)
  end
end
