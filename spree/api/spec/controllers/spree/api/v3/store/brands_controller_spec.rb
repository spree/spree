require 'spec_helper'

RSpec.describe Spree::Api::V3::Store::BrandsController, type: :controller do
  render_views

  include_context 'API v3 Store'

  let!(:brand) { create(:brand, store: store, name: 'Bosch') }

  before { request.headers['X-Spree-Api-Key'] = api_key.token }

  describe 'GET #index' do
    subject { get :index, as: :json }

    it "lists the store's brands alphabetically" do
      create(:brand, store: store, name: 'Acme')

      subject

      expect(response).to have_http_status(:ok)
      expect(json_response['data'].pluck('name')).to eq(%w[Acme Bosch])
    end

    it 'shows a shopper no back-office fields' do
      subject

      expect(json_response['data'].first.keys).to contain_exactly('id', 'name', 'slug')
    end

    it "hides another store's brands" do
      other = create(:brand, store: create(:store))

      subject

      expect(json_response['data'].pluck('id')).not_to include(other.prefixed_id)
    end

    it_behaves_like 'a list without N+1 queries' do
      let!(:records) { create_list(:brand, 3, store: store) }
    end
  end

  describe 'GET #show' do
    it 'finds a brand by prefixed ID' do
      get :show, params: { id: brand.prefixed_id }, as: :json

      expect(response).to have_http_status(:ok)
      expect(json_response['slug']).to eq('bosch')
    end

    it 'finds a brand by slug' do
      get :show, params: { id: 'bosch' }, as: :json

      expect(json_response['id']).to eq(brand.prefixed_id)
    end

    it 'finds a brand by a slug it used before' do
      brand.update!(slug: 'bosch-tools')

      get :show, params: { id: 'bosch' }, as: :json

      expect(response).to have_http_status(:ok)
      expect(json_response['slug']).to eq('bosch-tools')
    end

    it "returns 404 for another store's brand, by ID or slug" do
      other = create(:brand, store: create(:store), name: 'Elsewhere')

      get :show, params: { id: other.prefixed_id }, as: :json
      expect(response).to have_http_status(:not_found)

      get :show, params: { id: 'elsewhere' }, as: :json
      expect(response).to have_http_status(:not_found)
    end

    it 'returns 404 for a raw database ID' do
      get :show, params: { id: brand.id.to_s }, as: :json

      expect(response).to have_http_status(:not_found)
    end

    # Slug history is kept in one table for every store, so each lookup must
    # stay within the request's store.
    context 'when another store has a brand with the same slug' do
      let(:other_store) { create(:store) }
      let!(:other) { create(:brand, store: other_store, name: 'Bosch') }

      it "finds this store's brand by the shared slug" do
        get :show, params: { id: 'bosch' }, as: :json

        expect(json_response['id']).to eq(brand.prefixed_id)
      end

      it "never finds the other store's brand by a slug it used before" do
        # The other store renames last, so its row is the newest history
        # for `bosch`.
        brand.update!(slug: 'robert-bosch')
        other.update!(slug: 'bosch-pro')

        get :show, params: { id: 'bosch-pro' }, as: :json
        expect(response).to have_http_status(:not_found)

        get :show, params: { id: 'bosch' }, as: :json
        expect(json_response['id']).to eq(brand.prefixed_id)
      end
    end
  end
end
