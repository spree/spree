require 'spec_helper'

RSpec.describe Spree::Api::V3::Store::Collections::ProductsController, type: :controller do
  use_record_fixtures

  render_views

  include_context 'API v3 Store'

  let!(:collection) { Spree::Collection.create!(name: 'Collection 1', store: store, channels: [store.default_channel]) }
  let!(:in_product) { spree_products(:shirt).tap { |product| product.update!(status: 'active') } }
  let!(:out_product) { spree_products(:cap).tap { |product| product.update!(status: 'active') } }

  before do
    request.headers['X-Spree-Api-Key'] = api_key.token
    Spree::ProductCollection.create!(collection: collection, product: in_product, source: 'manual')
  end

  describe 'GET #index' do
    it 'returns only products in the collection' do
      get :index, params: { collection_id: collection.prefixed_id }

      expect(response).to have_http_status(:ok)
      ids = json_response['data'].pluck('id')
      expect(ids).to include(in_product.prefixed_id)
      expect(ids).not_to include(out_product.prefixed_id)
    end

    it 'resolves the collection by permalink' do
      get :index, params: { collection_id: collection.permalink }

      expect(response).to have_http_status(:ok)
      expect(json_response['data'].pluck('id')).to include(in_product.prefixed_id)
    end

    it 'returns not found for an unknown collection' do
      get :index, params: { collection_id: 'coll_nope' }

      expect(response).to have_http_status(:not_found)
    end

    # When `sort` is omitted, the collection's sort_order drives the default,
    # rendered from the internal space format ('price asc') to the API sort ('price').
    it "defaults to the collection's sort_order when the request omits sort" do
      cheap = spree_products(:belt).tap { |product| product.update!(status: 'active', prices: [{ currency: 'USD', amount: 5 }]) }
      pricey = spree_products(:scarf).tap { |product| product.update!(status: 'active', prices: [{ currency: 'USD', amount: 50 }]) }
      sorted = Spree::Collection.create!(name: 'Collection 2', store: store, sort_order: 'price asc', channels: [store.default_channel])
      Spree::ProductCollection.create!(collection: sorted, product: pricey, position: 1, source: 'manual')
      Spree::ProductCollection.create!(collection: sorted, product: cheap, position: 2, source: 'manual')

      get :index, params: { collection_id: sorted.prefixed_id }

      expect(response).to have_http_status(:ok)
      expect(json_response['data'].pluck('id')).to eq([cheap.prefixed_id, pricey.prefixed_id])
    end

    it "applies a price sort sent as a filter over the collection's default" do
      cheap = spree_products(:belt).tap { |product| product.update!(status: 'active', prices: [{ currency: 'USD', amount: 5 }]) }
      pricey = spree_products(:scarf).tap { |product| product.update!(status: 'active', prices: [{ currency: 'USD', amount: 50 }]) }
      sorted = Spree::Collection.create!(name: 'Collection 2', store: store, sort_order: 'price asc', channels: [store.default_channel])
      Spree::ProductCollection.create!(collection: sorted, product: pricey, position: 1, source: 'manual')
      Spree::ProductCollection.create!(collection: sorted, product: cheap, position: 2, source: 'manual')

      get :index, params: { collection_id: sorted.prefixed_id, q: { descend_by_price: '1' } }

      expect(response).to have_http_status(:ok)
      expect(json_response['data'].pluck('id')).to eq([pricey.prefixed_id, cheap.prefixed_id])
    end

    # Mirrors Store::CollectionsController#find_resource: a permalink that only
    # exists in the default locale must still resolve the PLP on a non-default
    # locale, so the detail page and its product listing stay in sync.
    context 'locale fallback', if: Spree::Collection.include?(Spree::TranslatableResource) do
      before do
        allow(store).to receive(:supported_locales_list).and_return(%w[en fr])
        allow(store).to receive(:default_locale).and_return('en')
      end

      it 'resolves the default-locale permalink on a non-default locale' do
        request.headers['x-spree-locale'] = 'fr'
        get :index, params: { collection_id: collection.permalink }

        expect(response).to have_http_status(:ok)
        expect(json_response['data'].pluck('id')).to include(in_product.prefixed_id)
      end
    end
  end

  describe 'an unpublished collection' do
    it 'returns not found' do
      hidden = Spree::Collection.create!(name: 'Collection 3', store: store)

      get :index, params: { collection_id: hidden.prefixed_id }

      expect(response).to have_http_status(:not_found)
    end
  end
end
