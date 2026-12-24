require 'spec_helper'

RSpec.describe Spree::Api::V3::Admin::Sellers::RolesController, type: :controller do
  use_record_fixtures

  render_views

  include_context 'API v3 Admin authenticated'

  let(:seller) { Spree::Seller.create!(store: store, name: 'Northwind') }

  before { request.headers.merge!(headers) }

  it 'lists the seller’s linked and developer-made roles, owner first' do
    Spree::SellerRole.create!(store: store, name: 'Packer', permissions: %w[read_orders])
    Spree::Role.default_admin_role(seller)
    Spree::Role.create!(resource: seller, name: 'custom', permissions: %w[read_products])

    get :index, params: { seller_id: seller.prefixed_id }, as: :json

    expect(response).to have_http_status(:ok)
    expect(json_response['data'].pluck('name')).to eq(%w[Owner custom Packer])
    expect(json_response['data'].last['seller_role_id']).to start_with('srole_')
  end

  it_behaves_like 'a list without N+1 queries' do
    subject { get :index, params: { seller_id: seller.prefixed_id }, as: :json }

    let!(:definitions) { %w[Packer Shipper].map { |name| Spree::SellerRole.create!(store: store, name: name, permissions: %w[read_orders]) } }
  end

  it 'offers the Owner role first for a seller nobody was invited to yet' do
    Spree::SellerRole.create!(store: store, name: 'Catalog', permissions: %w[write_products])

    get :index, params: { seller_id: seller.prefixed_id }, as: :json

    expect(json_response['data'].pluck('name')).to eq(%w[Owner Catalog])
  end

  it 'answers 404 for another store’s seller' do
    get :index, params: { seller_id: Spree::Seller.create!(store: spree_stores(:other), name: 'Elsewhere').prefixed_id }, as: :json

    expect(response).to have_http_status(:not_found)
  end
end
