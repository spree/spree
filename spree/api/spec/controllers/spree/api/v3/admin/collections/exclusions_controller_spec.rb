require 'spec_helper'

RSpec.describe Spree::Api::V3::Admin::Collections::ExclusionsController, type: :controller do
  use_record_fixtures

  render_views

  include_context 'API v3 Admin authenticated'

  let!(:collection) { Spree::Collection.create!(name: 'Collection 1', store: store) }
  let!(:product) { spree_products(:shirt) }
  let(:other_store) { spree_stores(:other) }

  before { request.headers.merge!(headers) }

  describe 'GET #index' do
    let!(:exclusion) { Spree::CollectionExclusion.create!(collection: collection, product: product) }

    it 'lists the excluded products' do
      get :index, params: { collection_id: collection.prefixed_id }, as: :json

      expect(response).to have_http_status(:ok)
      expect(json_response['data'].first).to include('id' => exclusion.prefixed_id, 'product_id' => product.prefixed_id)
    end

    it_behaves_like 'a list without N+1 queries' do
      subject { get :index, params: { collection_id: collection.prefixed_id, expand: 'product' }, as: :json }

      let!(:more_exclusions) do
        [spree_products(:cap), spree_products(:belt)].map do |excluded|
          Spree::CollectionExclusion.create!(
            collection: collection,
            product: excluded
          )
        end
      end
    end

    it "returns not found for another store's collection" do
      get :index, params: { collection_id: Spree::Collection.create!(
        name: 'Collection 2',
        store: other_store
      ).prefixed_id }, as: :json

      expect(response).to have_http_status(:not_found)
    end
  end

  describe 'POST #create' do
    before { Spree::ProductCollection.create!(source: 'rule', collection: collection, product: product) }

    it 'excludes the product and removes the membership the rules made' do
      post :create, params: { collection_id: collection.prefixed_id, product_id: product.prefixed_id }, as: :json

      expect(response).to have_http_status(:created)
      expect(collection.exclusions.reload.map(&:product)).to eq([product])
      expect(collection.products.reload).to be_empty
    end

    it 'refuses a hand-picked product, which is removed from the collection instead' do
      Spree::ProductCollection.where(collection: collection, product: product).update_all(source: 'manual')

      post :create, params: { collection_id: collection.prefixed_id, product_id: product.prefixed_id }, as: :json

      expect(response).to have_http_status(:unprocessable_content)
      expect(json_response.dig('error', 'message')).to match(/hand-picked/)
      expect(collection.products.reload).to contain_exactly(product)
    end

    it "returns not found for another store's product" do
      foreign = spree_products(:elsewhere)

      post :create, params: { collection_id: collection.prefixed_id, product_id: foreign.prefixed_id }, as: :json

      expect(response).to have_http_status(:not_found)
      expect(collection.exclusions.reload).to be_empty
    end

    it 'refuses excluding the same product twice' do
      Spree::CollectionExclusion.create!(collection: collection, product: product)

      post :create, params: { collection_id: collection.prefixed_id, product_id: product.prefixed_id }, as: :json

      expect(response).to have_http_status(:unprocessable_content)
    end
  end

  describe 'DELETE #destroy' do
    let!(:exclusion) { Spree::CollectionExclusion.create!(collection: collection, product: product) }

    it 'lifts the exclusion' do
      delete :destroy, params: { collection_id: collection.prefixed_id, id: exclusion.prefixed_id }, as: :json

      expect(response).to have_http_status(:no_content)
      expect(collection.exclusions.reload).to be_empty
    end
  end
end
