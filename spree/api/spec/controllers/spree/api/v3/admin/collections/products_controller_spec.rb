require 'spec_helper'

RSpec.describe Spree::Api::V3::Admin::Collections::ProductsController, type: :controller do
  use_record_fixtures

  render_views

  include_context 'API v3 Admin authenticated'

  let!(:collection) { Spree::Collection.create!(store: store, name: 'Summer Sale') }

  before { request.headers.merge!(headers) }

  def member_ids
    Spree::ProductCollection.where(collection_id: collection.id).order(:position).pluck(:product_id)
  end

  describe 'GET #index' do
    let!(:product_a) { spree_products(:shirt) }
    let!(:product_b) { spree_products(:cap) }
    let!(:product_c) { spree_products(:belt) }
    let!(:other_collection) { Spree::Collection.create!(name: 'Collection 2', store: store) }
    let!(:other_product) { spree_products(:scarf) }

    before do
      Spree::ProductCollection.create!(collection: collection, product: product_b, position: 1, source: 'manual')
      Spree::ProductCollection.create!(collection: collection, product: product_a, position: 2, source: 'manual')
      Spree::ProductCollection.create!(collection: collection, product: product_c, position: 3, source: 'manual')
      # A product in a different collection must not leak into this list.
      Spree::ProductCollection.create!(collection: other_collection, product: other_product, position: 1, source: 'manual')
    end

    it 'lists only the collection products, ordered by membership position' do
      get :index, params: { collection_id: collection.prefixed_id }, as: :json

      expect(response).to have_http_status(:ok)
      ids = json_response['data'].map { |p| p['id'] }
      expect(ids).to eq([product_b.prefixed_id, product_a.prefixed_id, product_c.prefixed_id])
      expect(ids).not_to include(other_product.prefixed_id)
    end

    it 'says how each product joined the collection' do
      Spree::ProductCollection.find_by(collection: collection, product: product_a).update!(source: 'rule')
      Spree::ProductCollection.find_by(collection: collection, product: product_c).update_columns(source: nil)

      get :index, params: { collection_id: collection.prefixed_id }, as: :json

      sources = json_response['data'].to_h { |row| [row['id'], row['membership_source']] }
      # A row from before 6.1 on a collection without rules was hand-picked.
      expect(sources).to eq(product_b.prefixed_id => 'manual', product_a.prefixed_id => 'rule', product_c.prefixed_id => 'manual')
    end

    # The filter joins product collections too; it used to share this
    # endpoint's join, so one row had to be in both collections.
    it 'filters by a sibling collection' do
      sibling = Spree::Collection.create!(name: 'Sibling', store: store)
      Spree::ProductCollection.create!(collection: sibling, product: product_a, position: 1, source: 'manual')

      get :index, params: { collection_id: collection.prefixed_id, q: { in_collection: sibling.prefixed_id } }, as: :json

      expect(response).to have_http_status(:ok)
      expect(json_response['data'].pluck('id')).to eq([product_a.prefixed_id])
    end

    it 'returns an empty list for a collection with no products' do
      empty = Spree::Collection.create!(name: 'Collection 3', store: store)
      get :index, params: { collection_id: empty.prefixed_id }, as: :json

      expect(response).to have_http_status(:ok)
      expect(json_response['data']).to eq([])
    end

    it 'lists the rule-materialized products of an automatic collection' do
      automatic = Spree::Collection.create!(
        name: 'Automatic Collection 1',
        automatic: true,
        rules_match_policy: 'all',
        store: store
      )
      member = spree_products(:gloves)
      Spree::ProductCollection.create!(collection: automatic, product: member, position: 1, source: 'rule')

      get :index, params: { collection_id: automatic.prefixed_id }, as: :json

      expect(response).to have_http_status(:ok)
      expect(json_response['data'].map { |p| p['id'] }).to include(member.prefixed_id)
    end
  end

  it_behaves_like 'a product membership surface' do
    let(:parent_route_params) { { collection_id: collection.prefixed_id } }
    let(:foreign_parent_route_params) do
      { collection_id: Spree::Collection.create!(name: 'Collection 4', store: spree_stores(:other)).prefixed_id }
    end

    def seed_member(product)
      Spree::Collections::AddProducts.call(collections: [collection], products: [product])
    end

    def member_products
      collection.products.reload.to_a
    end
  end

  describe 'collections with rules' do
    let!(:product) { spree_products(:shirt) }
    let!(:ruled) do
      Spree::Collection.create!(
        name: 'Automatic Collection 2',
        automatic: true,
        rules_match_policy: 'all',
        store: store
      )
    end

    before { Spree::CollectionRules::Tag.create!(collection: ruled, value: 'nothing-matches') }

    it 'hand-picks a product, marking the membership manual' do
      post :create, params: { collection_id: ruled.prefixed_id, product_ids: [product.prefixed_id] }, as: :json

      expect(response).to have_http_status(:created)
      expect(Spree::ProductCollection.find_by(collection: ruled, product: product).source).to eq('manual')
    end

    it 'turns a rule-matched membership into a hand-picked one' do
      Spree::ProductCollection.create!(collection: ruled, product: product, position: 1, source: 'rule')

      post :create, params: { collection_id: ruled.prefixed_id, product_ids: [product.prefixed_id] }, as: :json

      expect(Spree::ProductCollection.where(collection: ruled, product: product).pluck(:source)).to eq(['manual'])
    end

    it 'removes a hand-picked product' do
      Spree::ProductCollection.create!(collection: ruled, product: product, position: 1, source: 'manual')

      delete :destroy, params: { collection_id: ruled.prefixed_id, product_ids: [product.prefixed_id] }, as: :json

      expect(response).to have_http_status(:ok)
      expect(json_response).to eq('removed_count' => 1)
      expect(Spree::ProductCollection.where(collection: ruled, product: product)).to be_empty
    end

    it 'leaves a product the rules matched and reports nothing removed' do
      Spree::ProductCollection.create!(collection: ruled, product: product, position: 1, source: 'rule')

      delete :destroy, params: { collection_id: ruled.prefixed_id, product_ids: [product.prefixed_id] }, as: :json

      expect(response).to have_http_status(:ok)
      expect(json_response).to eq('removed_count' => 0)
      expect(Spree::ProductCollection.where(collection: ruled, product: product)).to exist
    end

    it 'repositions a product' do
      other = spree_products(:cap)
      Spree::ProductCollection.create!(collection: ruled, product: product, position: 1, source: 'rule')
      Spree::ProductCollection.create!(collection: ruled, product: other, position: 2, source: 'manual')

      patch :reposition, params: { collection_id: ruled.prefixed_id, id: other.prefixed_id, new_position: 0 }, as: :json

      expect(response).to have_http_status(:no_content)
      expect(Spree::ProductCollection.where(collection: ruled).order(:position).pluck(:product_id)).to eq([other.id, product.id])
    end
  end

  describe 'PATCH #reposition' do
    let!(:first)  { spree_products(:shirt) }
    let!(:second) { spree_products(:cap) }
    let!(:third)  { spree_products(:belt) }

    before do
      Spree::ProductCollection.create!(collection: collection, product: first, position: 1, source: 'manual')
      Spree::ProductCollection.create!(collection: collection, product: second, position: 2, source: 'manual')
      Spree::ProductCollection.create!(collection: collection, product: third, position: 3, source: 'manual')
    end

    it 'moves a product to the requested index' do
      patch :reposition, params: { collection_id: collection.prefixed_id, id: third.prefixed_id, new_position: 0 }, as: :json

      expect(response).to have_http_status(:no_content)
      expect(member_ids).to eq([third.id, first.id, second.id])
    end

    it 'returns 422 for a missing new_position' do
      patch :reposition, params: { collection_id: collection.prefixed_id, id: third.prefixed_id }, as: :json
      expect(response).to have_http_status(:unprocessable_content)
    end
  end
end
