require 'spec_helper'

RSpec.describe Spree::Api::V3::Admin::SellerRolesController, type: :controller do
  use_record_fixtures

  render_views

  include_context 'API v3 Admin authenticated'

  before { request.headers.merge!(headers) }

  describe 'GET #index' do
    subject { get :index, as: :json }

    before { Spree::SellerRole.create!(store: store, name: 'Packer', permissions: %w[read_orders]) }

    it 'lists the Owner role first, creating it on first use' do
      subject

      expect(json_response['data'].pluck('name')).to eq(%w[Owner Packer])
      expect(json_response['data'].first).to include('owner' => true, 'all_permissions' => true)
    end

    it 'leaves out keys the catalog no longer offers' do
      Spree::SellerRole.find_by!(name: 'Packer').update_columns(permissions: %w[read_orders read_gone])

      subject

      expect(json_response['data'].last['permissions']).to eq(%w[read_orders])
    end

    it 'does not list another store’s roles' do
      Spree::SellerRole.create!(store: spree_stores(:other), name: 'Elsewhere')

      subject

      expect(json_response['data'].pluck('name')).not_to include('Elsewhere')
    end

    it_behaves_like 'a list without N+1 queries'
  end

  describe 'POST #create' do
    it 'creates a role and links it to every seller' do
      seller = Spree::Seller.create!(store: store, name: 'Northwind')

      post :create, params: { name: 'Catalog', permissions: %w[write_products write_stock] }, as: :json

      expect(response).to have_http_status(:created)
      expect(seller.roles.find_by(seller_role_id: Spree::SellerRole.find_by_prefix_id(json_response['id']).id).name).to eq('Catalog')
    end

    it 'refuses a permission a seller cannot hold' do
      post :create, params: { name: 'Staffer', permissions: %w[write_settings] }, as: :json

      expect(response).to have_http_status(:unprocessable_content)
    end

    it 'cannot create a second Owner' do
      post :create, params: { name: 'Boss', owner: true, all_permissions: true }, as: :json

      expect(response).to have_http_status(:unprocessable_content)
      expect(store.seller_roles.where(owner: true).count).to eq(1)
    end
  end

  describe 'PATCH #update' do
    it 'narrows the Owner role to a fixed list' do
      owner = Spree::SellerRole.owner_for(store)

      patch :update, params: { id: owner.prefixed_id, all_permissions: false,
                               permissions: %w[write_seller_profile write_seller_team write_orders] }, as: :json

      expect(response).to have_http_status(:ok)
      expect(json_response).to include('all_permissions' => false, 'owner' => true)
    end
  end

  describe 'DELETE #destroy' do
    it 'refuses the Owner role' do
      delete :destroy, params: { id: Spree::SellerRole.owner_for(store).prefixed_id }, as: :json

      expect(response).to have_http_status(:unprocessable_content)
    end

    it 'refuses a role someone holds, naming the seller' do
      definition = Spree::SellerRole.create!(store: store, name: 'Packer')
      seller = Spree::Seller.create!(store: store, name: 'Northwind')
      seller.add_user(Spree.admin_user_class.create!(email: 'packer@example.com', password: 'secret123'),
                      seller.roles.find_by!(seller_role: definition))

      delete :destroy, params: { id: definition.prefixed_id }, as: :json

      expect(response).to have_http_status(:unprocessable_content)
      expect(json_response.to_s).to include('Northwind')
    end
  end

  describe 'POST #link_sellers' do
    it 'links owners not linked yet' do
      seller = Spree::Seller.create!(store: store, name: 'Northwind')
      role = Spree::Role.create!(resource: seller, name: 'admin', mutable: false, permissions: %w[read_orders])
      owner = Spree::SellerRole.owner_for(store)

      post :link_sellers, params: { id: owner.prefixed_id }, as: :json

      expect(response).to have_http_status(:ok)
      expect(role.reload.seller_role).to eq(owner)
      expect(json_response['unlinked_sellers_count']).to eq(0)
    end
  end
end
