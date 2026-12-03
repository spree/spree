require 'spec_helper'

RSpec.describe Spree::Api::V3::Admin::BrandsController, type: :controller do
  render_views

  include_context 'API v3 Admin authenticated'

  let(:store) { Spree::Store.default }

  before { request.headers.merge!(headers) }

  describe 'GET #index' do
    subject { get :index, as: :json }

    let!(:bosch) { create(:brand, store: store, name: 'Bosch') }

    it "lists the store's brands alphabetically" do
      create(:brand, store: store, name: 'Acme')

      subject

      expect(response).to have_http_status(:ok)
      expect(json_response['data'].pluck('name')).to eq(%w[Acme Bosch])
      expect(json_response['data'].last).to include('slug' => 'bosch', 'metadata' => {})
    end

    it 'sorts as asked' do
      create(:brand, store: store, name: 'Acme')

      get :index, params: { sort: '-name' }, as: :json

      expect(json_response['data'].pluck('name')).to eq(%w[Bosch Acme])
    end

    it "never lists another store's brands" do
      foreign = create(:brand, store: create(:store))

      subject

      expect(json_response['data'].pluck('id')).not_to include(foreign.prefixed_id)
    end

    it_behaves_like 'a list without N+1 queries' do
      let!(:records) { create_list(:brand, 3, store: store) }
    end
  end

  describe 'GET #show' do
    it "returns 404 for another store's brand" do
      foreign = create(:brand, store: create(:store))

      get :show, params: { id: foreign.prefixed_id }, as: :json

      expect(response).to have_http_status(:not_found)
    end
  end

  describe 'POST #create' do
    it 'creates a brand in the current store' do
      expect do
        post :create, params: { name: 'Black & Decker', metadata: { 'origin' => 'US' } }, as: :json
      end.to change(store.brands, :count).by(1)

      expect(response).to have_http_status(:created)
      expect(json_response).to include('name' => 'Black & Decker', 'slug' => 'black-and-decker',
                                       'metadata' => { 'origin' => 'US' })
    end

    it 'returns 422 without a name' do
      post :create, params: { slug: 'nameless' }, as: :json

      expect(response).to have_http_status(:unprocessable_content)
    end

    it 'returns 422 for a slug already used in this store' do
      create(:brand, store: store, name: 'Bosch')

      post :create, params: { name: 'Bosch Tools', slug: 'bosch' }, as: :json

      expect(response).to have_http_status(:unprocessable_content)
    end
  end

  describe 'PATCH #update' do
    let!(:brand) { create(:brand, store: store, name: 'Bosch') }

    it 'renames the brand and keeps its slug' do
      patch :update, params: { id: brand.prefixed_id, name: 'Robert Bosch' }, as: :json

      expect(response).to have_http_status(:ok)
      expect(json_response).to include('name' => 'Robert Bosch', 'slug' => 'bosch')
    end
  end

  describe 'DELETE #destroy' do
    let!(:brand) { create(:brand, store: store) }
    let!(:product) { create(:product, store: store, brand: brand) }

    it 'deletes the brand and keeps its products, without a brand' do
      delete :destroy, params: { id: brand.prefixed_id }, as: :json

      expect(response).to have_http_status(:no_content)
      expect(Spree::Brand.exists?(brand.id)).to be(false)
      expect(product.reload.brand_id).to be_nil
    end
  end
end
