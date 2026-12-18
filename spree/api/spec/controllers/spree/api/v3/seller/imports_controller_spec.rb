require 'spec_helper'

RSpec.describe Spree::Api::V3::Seller::ImportsController, type: :controller do
  render_views

  include_context 'API v3 Seller'

  let(:other_seller) { create(:seller, :approved, store: store) }

  before do
    request.headers['Authorization'] = "Bearer #{seller_jwt_token}"
    request.headers['X-Spree-Seller-Id'] = seller.prefixed_id
  end

  describe 'GET #index' do
    let!(:mine) { create(:product_import, store: store, seller: seller, user: seller_user) }
    let!(:theirs) { create(:product_import, store: store, seller: other_seller, user: seller_user) }
    let!(:operators) { create(:product_import, store: store, user: seller_user) }

    it 'leaves out the stock imports of a seller user who may not write stock' do
      stock = create(:stock_levels_import, store: store, seller: seller, user: seller_user)

      get :index, as: :json

      expect(json_response['data'].pluck('id')).not_to include(stock.prefixed_id)
    end

    it 'lists only the stock imports of a seller user who may write stock but not products' do
      seller_role.update!(permissions: %w[write_stock])
      stock = create(:stock_levels_import, store: store, seller: seller, user: seller_user)

      get :index, as: :json

      expect(response).to have_http_status(:ok)
      expect(json_response['data'].pluck('id')).to contain_exactly(stock.prefixed_id)
    end

    it "lists only this seller's imports" do
      get :index, as: :json

      expect(response).to have_http_status(:ok)
      expect(json_response['data'].pluck('id')).to contain_exactly(mine.prefixed_id)
    end
  end

  describe 'GET #show' do
    let!(:theirs) { create(:product_import, store: store, seller: other_seller, user: seller_user) }

    # 404 rather than 403: the caller cannot tell whether the id exists.
    it "404s on another seller's import" do
      get :show, params: { id: theirs.prefixed_id }, as: :json

      expect(response).to have_http_status(:not_found)
    end
  end

  describe 'POST #create' do
    # Proves the catalog reaches Spree::Import: this role holds exactly
    # `write_products`, so a subject list without the import models would pass
    # the key gate and then be refused by CanCanCan.
    it 'creates an import owned by the seller' do
      post :create, params: { type: 'products' }, as: :json

      expect(response).to have_http_status(:created)
      expect(Spree::Import.last.owner).to eq(seller)
    end

    context 'with a stock levels import' do
      it 'needs the stock permission as well' do
        post :create, params: { type: 'stock_levels' }, as: :json

        expect(response).to have_http_status(:forbidden)
      end

      it 'creates one for a seller who may write stock' do
        seller_role.update!(permissions: %w[write_stock])

        post :create, params: { type: 'stock_levels' }, as: :json

        expect(response).to have_http_status(:created)
        expect(Spree::Imports::StockLevels.last.seller).to eq(seller)
      end
    end

    it 'refuses a type that is not a seller\'s to run' do
      post :create, params: { type: 'customers' }, as: :json

      expect(response).not_to have_http_status(:created)
      expect(Spree::Imports::Customers.count).to eq(0)
    end
  end

  describe 'GET #template' do
    it 'serves the products template' do
      get :template, params: { type: 'products' }, as: :json

      expect(response).to have_http_status(:ok)
      expect(response.body).to include('slug')
    end

    # A seller's import writes no custom fields, so their template offers none.
    it 'offers no custom field columns' do
      create(:custom_field_definition, store: store, resource_type: 'Spree::Product', namespace: 'internal', key: 'margin')

      get :template, params: { type: 'products' }, as: :json

      expect(response.body).not_to include('custom_field.')
    end

    it '422s for a type outside the seller allowlist' do
      get :template, params: { type: 'customers' }, as: :json

      expect(response).to have_http_status(:unprocessable_content)
    end
  end
end
