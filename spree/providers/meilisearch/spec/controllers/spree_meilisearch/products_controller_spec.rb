require 'spec_helper'

# The Store API products controller delegating to the Meilisearch provider —
# the wiring that only holds when this gem is installed. Provider-agnostic
# controller behaviour is covered by spree_api's own products controller spec.
RSpec.describe Spree::Api::V3::Store::ProductsController, type: :controller do
  use_record_fixtures

  # The dummy app mounts only spree_core's routes, so drive the real controller
  # through an anonymous subclass rather than the named route.
  controller(Spree::Api::V3::Store::ProductsController) {}

  render_views

  include_context 'API v3 Store'

  let!(:product) { spree_products(:shirt).tap { |product| product.update!(status: 'active') } }
  let!(:product2) { spree_products(:cap).tap { |product| product.update!(status: 'active') } }
  let!(:draft_product) { spree_products(:belt).tap { |product| product.update!(status: 'draft') } }

  before do
    request.headers['X-Spree-Api-Key'] = api_key.token
  end

  after do
    I18n.locale = store.default_locale
  end

  describe 'GET #index' do
    let(:mock_client) { instance_double(::Meilisearch::Client) }
    let(:mock_index) { double('Meilisearch::Index') }

    before do
      allow(Spree).to receive(:search_provider).and_return('SpreeMeilisearch::SearchProvider')
      allow(::Meilisearch::Client).to receive(:new).and_return(mock_client)
      allow(mock_client).to receive(:index).and_return(mock_index)
    end

    after do
      allow(Spree).to receive(:search_provider).and_call_original
    end

    it 'searches via Meilisearch when q[search] is present' do
      allow(mock_index).to receive(:search).and_return({
        'hits' => [{ 'product_id' => product.prefixed_id }],
        'totalHits' => 1,
        'facetDistribution' => {}
      })

      get :index, params: { q: { search: 'shirt' } }

      expect(response).to have_http_status(:ok)
      expect(mock_index).to have_received(:search).with('shirt', hash_including(:page, :hits_per_page))

      ids = json_response['data'].map { |p| p['id'] }
      expect(ids).to include(product.prefixed_id)
      expect(ids).not_to include(product2.prefixed_id)
    end

    it 'respects AR scope visibility (does not return draft products from Meilisearch)' do
      allow(mock_index).to receive(:search).and_return({
        'hits' => [{ 'product_id' => product.prefixed_id }, { 'product_id' => draft_product.prefixed_id }],
        'totalHits' => 2,
        'facetDistribution' => {}
      })

      get :index, params: { q: { search: 'test' } }

      expect(response).to have_http_status(:ok)
      ids = json_response['data'].map { |p| p['id'] }
      expect(ids).to include(product.prefixed_id)
      expect(ids).not_to include(draft_product.prefixed_id)
    end

    it 'uses Meilisearch for browsing without search query' do
      allow(mock_index).to receive(:search).and_return({
        'hits' => [{ 'product_id' => product.prefixed_id }, { 'product_id' => product2.prefixed_id }],
        'totalHits' => 2,
        'facetDistribution' => {}
      })

      get :index

      expect(response).to have_http_status(:ok)
      expect(mock_index).to have_received(:search)
      expect(json_response['data'].size).to eq(2)
    end

    it 'filters by current locale in Meilisearch' do
      allow(mock_index).to receive(:search).and_return({
        'hits' => [{ 'product_id' => product.prefixed_id }],
        'totalHits' => 1,
        'facetDistribution' => {}
      })

      get :index

      expect(response).to have_http_status(:ok)
      expect(mock_index).to have_received(:search).with(anything, hash_including(
        filter: include("locale = '#{store.default_locale}'")
      ))
    end

    it 'filters by current currency in Meilisearch' do
      allow(mock_index).to receive(:search).and_return({
        'hits' => [{ 'product_id' => product.prefixed_id }],
        'totalHits' => 1,
        'facetDistribution' => {}
      })

      get :index

      expect(response).to have_http_status(:ok)
      expect(mock_index).to have_received(:search).with(anything, hash_including(
        filter: include("currency = '#{store.default_currency}'")
      ))
    end

    it 'filters by store_id in Meilisearch' do
      allow(mock_index).to receive(:search).and_return({
        'hits' => [{ 'product_id' => product.prefixed_id }],
        'totalHits' => 1,
        'facetDistribution' => {}
      })

      get :index

      expect(response).to have_http_status(:ok)
      expect(mock_index).to have_received(:search).with(anything, hash_including(
        filter: include("store_ids = '#{store.id}'")
      ))
    end

    # What a storefront's seller page lists.
    it 'filters by seller in Meilisearch' do
      seller = spree_sellers(:newcomer)
      allow(mock_index).to receive(:search).and_return({ 'hits' => [], 'totalHits' => 0, 'facetDistribution' => {} })

      get :index, params: { q: { seller_id_eq: seller.prefixed_id } }

      expect(response).to have_http_status(:ok)
      expect(mock_index).to have_received(:search).
        with(anything, hash_including(filter: include("seller_id = '#{seller.prefixed_id}'")))
    end

    it 'always filters by active status in Meilisearch' do
      allow(mock_index).to receive(:search).and_return({
        'hits' => [{ 'product_id' => product.prefixed_id }],
        'totalHits' => 1,
        'facetDistribution' => {}
      })

      get :index

      expect(response).to have_http_status(:ok)
      expect(mock_index).to have_received(:search).with(anything, hash_including(
        filter: include("status = 'active'")
      ))
    end

    it 'preserves Meilisearch sort order in the response' do
      allow(mock_index).to receive(:search).and_return({
        'hits' => [{ 'product_id' => product2.prefixed_id }, { 'product_id' => product.prefixed_id }],
        'totalHits' => 2,
        'facetDistribution' => {}
      })

      get :index, params: { sort: '-price' }

      expect(response).to have_http_status(:ok)
      ids = json_response['data'].map { |p| p['id'] }
      expect(ids).to eq([product2.prefixed_id, product.prefixed_id])
    end

    describe 'catalog narrowing' do
      before do
        allow(mock_index).to receive(:search).and_return({
          'hits' => [{ 'product_id' => product.prefixed_id }],
          'totalHits' => 1,
          'facetDistribution' => {}
        })
      end

      it 'leaves the catalogs out for a buyer no catalog narrows' do
        get :index

        expect(mock_index).to have_received(:search).with(anything, satisfy { |params|
          params[:filter].none? { |condition| condition.start_with?('catalog_ids') }
        })
      end

      it 'keeps the count and pages of a catalog buyer to the products the catalog holds' do
        company = Spree::Company.create!(name: 'Acme Corp 1', store: store)
        catalog = Spree::Catalog.create!(name: 'Wholesale Catalog 1', active: true, store: store)
        Spree::CatalogAssignment.create!(catalog: catalog, assignable: company)
        catalog.add_products([product.id])
        Spree::CompanyMembership.create!(company: company, customer: user)
        request.headers['Authorization'] = "Bearer #{jwt_token}"

        get :index

        expect(response).to have_http_status(:ok)
        expect(mock_index).to have_received(:search).
          with(anything, hash_including(filter: include("catalog_ids IN ['#{catalog.prefixed_id}']")))
        expect(json_response['meta']['count']).to eq(1)
      end
    end
  end
end
