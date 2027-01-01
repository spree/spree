require 'spec_helper'
require 'meilisearch'

RSpec.describe SpreeMeilisearch::SearchProvider do
  use_record_fixtures

  let(:store) { @default_store }
  let(:provider) { described_class.new(store) }
  let(:mock_client) { instance_double(::Meilisearch::Client) }
  let(:mock_index) { double('MeiliSearch::Index') }

  let!(:product_1) { spree_products(:shirt).tap { |product| product.update!(name: 'Blue Shirt') } }
  let!(:product_2) { spree_products(:cap).tap { |product| product.update!(name: 'Red Pants') } }

  let(:company) { Spree::Company.create!(name: 'Acme Corp 1', store: store) }
  let(:catalog) { Spree::Catalog.create!(name: 'Wholesale Catalog 1', active: true, store: store) }

  # A company buyer whose catalog holds product_1 alone, unless told otherwise.
  def catalog_buyer(products = [product_1])
    Spree::CatalogAssignment.create!(catalog: catalog, assignable: company)
    catalog.add_products(products.map(&:id))
    spree_customers(:jane).tap { |buyer| Spree::CompanyMembership.create!(company: company, customer: buyer) }
  end

  def provider_for(customer, **options)
    described_class.new(store, **options).tap { |provider| provider.customer = customer }
  end

  def catalog_conditions(params)
    params[:filter].grep(/\Acatalog_ids/)
  end

  before do
    allow(::Meilisearch::Client).to receive(:new).and_return(mock_client)
    allow(mock_client).to receive(:index).and_return(mock_index)
    allow(mock_index).to receive(:update_filterable_attributes)
    allow(mock_index).to receive(:update_sortable_attributes)
    allow(mock_index).to receive(:update_searchable_attributes)
    allow(mock_index).to receive(:update_distinct_attribute)
    allow(mock_index).to receive(:delete_documents)
  end

  describe '#search_and_filter' do
    let(:ms_response) do
      {
        'hits' => [
          { 'product_id' => product_1.prefixed_id },
          { 'product_id' => product_2.prefixed_id }
        ],
        'totalHits' => 2,
        'facetDistribution' => {
          'in_stock' => { 'true' => 2 },
          'price' => { '19.99' => 1, '29.99' => 1 }
        }
      }
    end

    before do
      allow(mock_index).to receive(:search).and_return(ms_response)
    end

    it 'queries Meilisearch with the search term' do
      expect(mock_index).to receive(:search).with('shirt', hash_including(:page, :hits_per_page))
      provider.search_and_filter(scope: store.products, query: 'shirt')
    end

    it 'returns products from the AR scope matching Meilisearch IDs' do
      result = provider.search_and_filter(scope: store.products, query: 'shirt')
      expect(result.products).to include(product_1, product_2)
    end

    it 'returns total count from Meilisearch' do
      result = provider.search_and_filter(scope: store.products, query: 'shirt')
      expect(result.total_count).to eq(2)
    end

    context 'on a channel that hides a category' do
      let(:channel) { store.default_channel }

      before { allow(Spree::Current).to receive(:channel).and_return(channel) }

      it 'leaves category names out of the search, so a hidden one cannot find its products' do
        Spree::Category.create!(name: 'Category 1', store: store)

        expect(mock_index).to receive(:search).with('clearance', satisfy { |p|
          p[:attributes_to_search_on].exclude?('category_names') && p[:attributes_to_search_on].include?('name')
        }).and_return(ms_response)

        provider.search_and_filter(scope: store.products, query: 'clearance')
      end

      it 'adds nothing to a listing with no search term' do
        Spree::Category.create!(name: 'Category 2', store: store)

        expect(mock_index).to receive(:search).with('', satisfy { |p| !p.key?(:attributes_to_search_on) }).and_return(ms_response)

        provider.search_and_filter(scope: store.products)
      end

      it 'searches every attribute while the channel shows all categories' do
        category = Spree::Category.create!(name: 'Category 3', store: store)
        channel.publish_records(Spree::Category, category.id)

        expect(mock_index).to receive(:search).with('shirt', satisfy { |p| !p.key?(:attributes_to_search_on) }).and_return(ms_response)

        provider.search_and_filter(scope: store.products, query: 'shirt')
      end
    end

    context 'listing all products (no query, no filters)' do
      it 'searches an empty query with only system conditions and no facets' do
        expect(mock_index).to receive(:search).with('', satisfy { |p|
          p[:filter].include?("status = 'active'") && !p.key?(:facets)
        }).and_return(ms_response)

        provider.search_and_filter(scope: store.products)
      end

      # The same rule as Product.available_in_market, so the index counts and
      # pages what the database would return.
      it 'keeps to what the current market may buy' do
        market = create_market(countries: [Spree::Country.by_iso('FR')], name: 'Market 1', store: store)
        allow(Spree::Current).to receive(:market).and_return(market)

        expect(mock_index).to receive(:search).with('', satisfy { |p|
          p[:filter].include?("(market_availability NOT EXISTS OR market_availability = 'all' OR " \
                              "(market_availability = 'all_except' AND NOT market_ids = '#{market.id}') OR " \
                              "(market_availability = 'only' AND market_ids = '#{market.id}'))")
        }).and_return(ms_response)

        provider.search_and_filter(scope: store.products)
      end

      it 'returns the products and total' do
        result = provider.search_and_filter(scope: store.products)

        expect(result.products).to include(product_1, product_2)
        expect(result.total_count).to eq(2)
      end
    end

    # Totals and pages come from the index, so the buyer's catalogs have to be
    # a condition on it: every document lists the catalogs its product is in.
    context 'for a buyer narrowed to a catalog' do
      it 'asks only for the documents that list the catalog' do
        buyer = catalog_buyer
        expect(mock_index).to receive(:search).
          with('', satisfy { |params| catalog_conditions(params) == ["catalog_ids IN ['#{catalog.prefixed_id}']"] }).
          and_return(ms_response.merge('hits' => [{ 'product_id' => product_1.prefixed_id }], 'totalHits' => 1))

        result = provider_for(buyer).search_and_filter(scope: store.products, limit: 1)

        expect(result.products).to eq([product_1])
        expect(result.total_count).to eq(1)
        expect(result.pagy.pages).to eq(1)
      end

      it 'follows the company the request names when the buyer has several' do
        buyer = catalog_buyer
        Spree::CompanyMembership.create!(company: Spree::Company.create!(name: 'Globex', store: store), customer: buyer)
        Spree::Current.store = store
        asked = []
        allow(mock_index).to receive(:search) do |_query, params|
          asked << catalog_conditions(params)
          ms_response
        end

        provider_for(buyer).search_and_filter(scope: store.products)
        Spree::Current.buy_for(company, customer: buyer)
        provider_for(buyer).search_and_filter(scope: store.products)

        expect(asked).to eq([[], ["catalog_ids IN ['#{catalog.prefixed_id}']"]])
      end

      it 'sends the catalogs, never the products they hold' do
        buyer = catalog_buyer([product_1, product_2])
        expect(mock_index).to receive(:search).
          with('', satisfy { |params| params[:filter].none? { |condition| condition.include?('prod_') } }).
          and_return(ms_response)

        provider_for(buyer).search_and_filter(scope: store.products)
      end

      it 'names every catalog when several narrow the buyer' do
        buyer = catalog_buyer
        other = Spree::Catalog.create!(name: 'Wholesale Catalog 2', active: true, store: store)
        Spree::CatalogAssignment.create!(catalog: other, assignable: company)
        other.add_products([product_2.id])

        expect(mock_index).to receive(:search).with('', satisfy { |params|
          catalog_conditions(params).first.scan(/'([^']+)'/).flatten.sort == [catalog.prefixed_id, other.prefixed_id].sort
        }).and_return(ms_response)

        provider_for(buyer).search_and_filter(scope: store.products)
      end
    end

    it 'narrows a guest to the default catalog of the channel' do
      catalog.add_products([product_1.id])
      Spree::Current.channel.update!(default_catalog: catalog)

      expect(mock_index).to receive(:search).
        with('', satisfy { |params| catalog_conditions(params) == ["catalog_ids IN ['#{catalog.prefixed_id}']"] }).
        and_return(ms_response)

      provider.search_and_filter(scope: store.products)
    end

    # A catalog with no products only prices: it hides nothing, so a buyer
    # holding one sees the whole range.
    it 'leaves the catalogs out for a buyer whose catalog only prices' do
      buyer = catalog_buyer([])

      expect(mock_index).to receive(:search).with('', satisfy { |params| catalog_conditions(params).empty? }).and_return(ms_response)

      provider_for(buyer).search_and_filter(scope: store.products)
    end

    it 'leaves the catalogs out for a buyer no catalog narrows' do
      expect(mock_index).to receive(:search).with('', satisfy { |params| catalog_conditions(params).empty? }).and_return(ms_response)

      provider.search_and_filter(scope: store.products)
    end

    it 'leaves the catalogs out for the back office' do
      buyer = catalog_buyer

      expect(mock_index).to receive(:search).with('', satisfy { |params| catalog_conditions(params).empty? }).and_return(ms_response)

      provider_for(buyer, audience: nil).search_and_filter(scope: store.products)
    end

    context 'with no results' do
      let(:ms_response) { { 'hits' => [], 'totalHits' => 0, 'facetDistribution' => {} } }

      it 'returns empty relation' do
        result = provider.search_and_filter(scope: store.products, query: 'nonexistent')
        expect(result.products).to be_empty
        expect(result.total_count).to eq(0)
      end
    end

    context 'with price filter' do
      it 'passes price filter to Meilisearch' do
        expect(mock_index).to receive(:search).with(anything, hash_including(
          filter: include('price >= 10')
        )).and_return(ms_response)

        provider.search_and_filter(scope: store.products, filters: { 'price_gte' => '10' })
      end

      it 'keeps a decimal bound exact and drops one that is not a finite number' do
        expect(mock_index).to receive(:search) do |_query, options|
          expect(options[:filter]).to include('price <= 19.99')
          expect(options[:filter]).not_to include(a_string_starting_with('price >='))
          ms_response
        end

        provider.search_and_filter(scope: store.products, filters: { 'price_gte' => '1e1000000000000000000', 'price_lte' => '19.99' })
      end

      it 'ignores price filters and sorts while the shopper may not see prices' do
        Spree::Current.prices_hidden = true

        expect(mock_index).to receive(:search) do |_query, options|
          expect(options[:filter]).not_to include(a_string_starting_with('price'))
          expect(options).not_to have_key(:sort)
          ms_response
        end

        provider.search_and_filter(scope: store.products, filters: { 'price_gte' => '10', 'price_lte' => '20' }, sort: '-price')
      end
    end

    context 'with in_stock filter' do
      it 'passes stock filter to Meilisearch' do
        expect(mock_index).to receive(:search).with(anything, hash_including(
          filter: include('in_stock = true')
        )).and_return(ms_response)

        provider.search_and_filter(scope: store.products, filters: { 'in_stock' => '1' })
      end

      it 'reads it off as Ransack does, so false leaves it off' do
        expect(mock_index).to receive(:search).with(anything, hash_including(
          filter: satisfy { |conditions| conditions.exclude?('in_stock = true') }
        )).and_return(ms_response)

        provider.search_and_filter(scope: store.products, filters: { 'in_stock' => 'false' })
      end

      # A value only a sold-out variant carries must not match while the
      # shopper asks for stock.
      it 'matches option values against the in-stock variants' do
        value = Spree::OptionValue.create!(
          option_type: Spree::OptionType.create!(name: 'option-type-1', label: 'Option Type 1'),
          name: 'option-value-1',
          label: 'Option Value 1'
        )

        expect(mock_index).to receive(:search).with(anything, hash_including(
          filter: include("in_stock_option_value_ids = '#{value.prefixed_id}'")
        )).and_return(ms_response)

        provider.search_and_filter(scope: store.products, filters: { 'in_stock' => '1', 'with_option_value_ids' => [value.prefixed_id] })
      end
    end

    context 'with in_collection filter' do
      let(:collection) { Spree::Collection.create!(name: 'Collection 1') }

      it 'passes the collection_ids filter to Meilisearch (non-manual sort)' do
        expect(mock_index).to receive(:search).with(anything, hash_including(
          filter: include("collection_ids = '#{collection.prefixed_id}'")
        )).and_return(ms_response)

        # A non-manual sort keeps the collection_ids filter; a blank/manual sort
        # instead routes to the grouping_id membership docs (covered below).
        provider.search_and_filter(scope: store.products, sort: 'price', filters: { 'in_collection' => collection.prefixed_id })
      end

      it 'ignores a value that is not a prefixed id' do
        expect(mock_index).to receive(:search).with(anything, satisfy { |params|
          params[:filter].none? { |c| c.to_s.include?('collection_ids') }
        }).and_return(ms_response)

        provider.search_and_filter(scope: store.products, filters: { 'in_collection' => '123' })
      end
    end

    context 'with a seller filter' do
      let(:seller) { spree_sellers(:newcomer) }

      def seller_conditions(params)
        params[:filter].grep(/\Aseller_id/)
      end

      it 'narrows to the seller named by prefixed id' do
        expect(mock_index).to receive(:search).with(anything, satisfy { |params|
          seller_conditions(params) == ["seller_id = '#{seller.prefixed_id}'"]
        }).and_return(ms_response)

        provider.search_and_filter(scope: store.products, filters: { 'seller_id_eq' => seller.prefixed_id })
      end

      # The Store API decodes prefixed ids before calling the provider.
      it 'narrows to the seller named by database id' do
        expect(mock_index).to receive(:search).with(anything, satisfy { |params|
          seller_conditions(params) == ["seller_id = '#{seller.prefixed_id}'"]
        }).and_return(ms_response)

        provider.search_and_filter(scope: store.products, filters: { 'seller_id_eq' => seller.id })
      end

      it 'narrows to any of the sellers named in seller_id_in' do
        other_seller = spree_sellers(:other_newcomer)

        expect(mock_index).to receive(:search).with(anything, satisfy { |params|
          seller_conditions(params) == ["seller_id IN ['#{seller.prefixed_id}', '#{other_seller.prefixed_id}']"]
        }).and_return(ms_response)

        provider.search_and_filter(scope: store.products, filters: { 'seller_id_in' => [seller.id, other_seller.prefixed_id] })
      end

      it 'matches nothing for a value that names no seller, rather than everything' do
        expect(mock_index).to receive(:search).with(anything, satisfy { |params|
          seller_conditions(params) == ["seller_id = '#{Spree::Seller.prefixed_id_for(0)}'"]
        }).and_return(ms_response)

        provider.search_and_filter(scope: store.products, filters: { 'seller_id_eq' => "x' OR status = 'draft" })
      end

      it 'accepts any database id a prefixed id can encode, and nothing past that' do
        largest = Sqids.max_value

        expect(mock_index).to receive(:search).with(anything, satisfy { |params|
          seller_conditions(params) == ["seller_id IN ['#{Spree::Seller.prefixed_id_for(largest)}', '#{Spree::Seller.prefixed_id_for(0)}']"]
        }).and_return(ms_response)

        provider.search_and_filter(scope: store.products, filters: { 'seller_id_in' => [largest.to_s, (largest + 1).to_s] })
      end

      # An empty multi-select sends `seller_id_in[]=`, which the database provider ignores.
      it 'ignores blank entries in seller_id_in' do
        expect(mock_index).to receive(:search).with(anything, satisfy { |params|
          seller_conditions(params).empty?
        }).and_return(ms_response)

        provider.search_and_filter(scope: store.products, filters: { 'seller_id_in' => [''] })
      end
    end

    context 'with sort' do
      it 'passes price sort to Meilisearch' do
        expect(mock_index).to receive(:search).with(anything, hash_including(
          sort: ['price:asc']
        )).and_return(ms_response)

        provider.search_and_filter(scope: store.products, sort: 'price')
      end

      it 'passes descending price sort' do
        expect(mock_index).to receive(:search).with(anything, hash_including(
          sort: ['price:desc']
        )).and_return(ms_response)

        provider.search_and_filter(scope: store.products, sort: '-price')
      end
    end

    context 'with pagination' do
      it 'passes page and hits_per_page (exhaustive mode so distinct counts are exact)' do
        expect(mock_index).to receive(:search).with(anything, hash_including(page: 2, hits_per_page: 25)).and_return(ms_response)

        provider.search_and_filter(scope: store.products, page: 2, limit: 25)
      end
    end

    context 'pagination result (pagy built from totalHits)' do
      let(:ms_response) do
        { 'hits' => [{ 'product_id' => product_1.prefixed_id }], 'totalHits' => 50, 'facetDistribution' => {} }
      end

      it 'builds a pagy spanning all pages with a next page' do
        result = provider.search_and_filter(scope: store.products, page: 1, limit: 25)

        expect(result.total_count).to eq(50)
        expect(result.pagy.count).to eq(50)
        expect(result.pagy.pages).to eq(2)
        expect(result.pagy.page).to eq(1)
        expect(result.pagy.next).to eq(2)
      end
    end

    context 'with manual (position) sort on a grouping' do
      it 'queries the grouping_id membership docs sorted by position (collection)' do
        expect(mock_index).to receive(:search).with(anything, satisfy { |p|
          p[:filter].include?("grouping_id = 'coll_Manual1'") &&
            p[:filter].none? { |c| c.to_s.include?('collection_ids') } &&
            p[:sort] == ['position:asc']
        }).and_return(ms_response)

        provider.search_and_filter(scope: store.products, sort: 'manual', filters: { 'in_collection' => 'coll_Manual1' })
      end

      it 'defaults a grouping page with no sort param to manual' do
        expect(mock_index).to receive(:search).with(anything, satisfy { |p|
          p[:filter].include?("grouping_id = 'coll_Manual1'") && p[:sort] == ['position:asc']
        }).and_return(ms_response)

        provider.search_and_filter(scope: store.products, filters: { 'in_collection' => 'coll_Manual1' })
      end

      it 'works for a category grouping' do
        expect(mock_index).to receive(:search).with(anything, satisfy { |p|
          p[:filter].include?("grouping_id = 'ctg_Manual1'") && p[:sort] == ['position:asc']
        }).and_return(ms_response)

        provider.search_and_filter(scope: store.products, sort: 'manual', filters: { 'in_category' => 'ctg_Manual1' })
      end

      it 'ignores manual sort without a grouping (falls back to default ranking)' do
        expect(mock_index).to receive(:search).with(anything, satisfy { |p| p[:sort].nil? }).and_return(ms_response)

        provider.search_and_filter(scope: store.products, sort: 'manual')
      end
    end

    context 'with sort order preservation' do
      it 'returns products in the order Meilisearch returned them' do
        reversed_response = {
          'hits' => [
            { 'product_id' => product_2.prefixed_id },
            { 'product_id' => product_1.prefixed_id }
          ],
          'totalHits' => 2,
          'facetDistribution' => {}
        }
        allow(mock_index).to receive(:search).and_return(reversed_response)

        result = provider.search_and_filter(scope: store.products, query: 'shirt')
        expect(result.products).to eq([product_2, product_1])
      end
    end

    context 'with visibility scope' do
      it 'intersects Meilisearch results with AR scope' do
        restricted_scope = store.products.where(id: product_1.id)
        result = provider.search_and_filter(scope: restricted_scope, query: 'shirt')
        expect(result.products).to include(product_1)
        expect(result.products).not_to include(product_2)
      end
    end

    # A newly added filterable or sortable attribute referenced before the
    # index settings were refreshed rejects the whole query on upgraded
    # stores — the provider must push settings and retry instead of serving
    # an empty listing until a reindex.
    context 'when a filter attribute is not yet filterable' do
      before do
        error = ::Meilisearch::ApiError.new(
          400, 'Bad Request',
          { 'code' => 'invalid_search_filter', 'message' => 'Attribute `preorder` is not filterable.' }
        )
        calls = 0
        allow(mock_index).to receive(:search) do
          calls += 1
          raise error if calls == 1

          ms_response
        end
      end

      it 'pushes index settings and retries the search once' do
        expect(mock_index).to receive(:update_filterable_attributes)

        result = provider.search_and_filter(scope: store.products, query: 'shirt')
        expect(result.products).to include(product_1, product_2)
      end
    end

    context 'when a sort attribute is not yet sortable' do
      before do
        error = ::Meilisearch::ApiError.new(
          400, 'Bad Request',
          { 'code' => 'invalid_search_sort', 'message' => 'Attribute `cf_custom_label` is not sortable.' }
        )
        calls = 0
        allow(mock_index).to receive(:search) do
          calls += 1
          raise error if calls == 1

          ms_response
        end
      end

      it 'pushes index settings and retries the search once' do
        expect(mock_index).to receive(:update_sortable_attributes)

        result = provider.search_and_filter(scope: store.products, query: 'shirt', sort: 'cf_custom_label')
        expect(result.products).to include(product_1, product_2)
      end
    end

    # The index is created by the first product write, so a store nothing has
    # been indexed for has none yet.
    context 'when the store has no index yet' do
      before do
        error = Meilisearch::ApiError.new(
          404, 'Not Found',
          { 'code' => 'index_not_found', 'message' => "Index `#{store.code}_products` not found." }
        )
        allow(mock_index).to receive(:search).and_raise(error)
      end

      it 'returns an empty result without reporting an error' do
        expect(Rails.error).not_to receive(:report)

        result = provider.search_and_filter(scope: store.products, query: 'shirt')

        expect(result.products).to be_empty
        expect(result.total_count).to eq(0)
      end

      it 'does not create the index or push settings' do
        expect(mock_index).not_to receive(:update_filterable_attributes)

        provider.search_and_filter(scope: store.products)
      end
    end

    context 'when Meilisearch API fails' do
      before do
        allow(mock_index).to receive(:search).and_raise(Meilisearch::ApiError.new(500, 'Internal Server Error', { 'code' => 'internal' }))
      end

      it 'reports the error and returns an empty result' do
        expect(Rails.error).to receive(:report).with(an_instance_of(Meilisearch::ApiError), hash_including(handled: true))

        result = provider.search_and_filter(scope: store.products, query: 'shirt')
        expect(result.total_count).to eq(0)
      end
    end
  end

  describe '#filters' do
    let(:ms_response) do
      {
        'hits' => [],
        'totalHits' => 2,
        'processingTimeMs' => 1,
        'facetDistribution' => {
          'in_stock' => { 'true' => 2 },
          'price' => { '19.99' => 1, '29.99' => 1 }
        }
      }
    end

    before do
      allow(mock_index).to receive(:search).and_return(ms_response)
    end

    it 'returns facets from Meilisearch' do
      result = provider.filters(scope: store.products, query: 'shirt')
      expect(result.filters).to be_an(Array)

      price_filter = result.filters.find { |f| f[:type] == 'price_range' }
      expect(price_filter).to be_present
      expect(price_filter[:min]).to eq(19.99)
      expect(price_filter[:max]).to eq(29.99)
    end

    it "counts only the seller's products on a seller page" do
      seller = spree_sellers(:newcomer)

      expect(mock_index).to receive(:search).
        with(anything, hash_including(filter: include("seller_id = '#{seller.prefixed_id}'"))).and_return(ms_response)

      provider.filters(scope: store.products, filters: { 'seller_id_eq' => seller.id })
    end

    context 'when Meilisearch reports facet stats' do
      # facetDistribution is capped at maxValuesPerFacet, so on a large result
      # set its keys are a truncated sample. facetStats covers every match.
      let(:ms_response) do
        super().merge('facetStats' => { 'price' => { 'min' => 4.99, 'max' => 199.0 } })
      end

      it 'takes the price range from the stats rather than the truncated distribution' do
        result = provider.filters(scope: store.products, query: 'shirt')

        price_filter = result.filters.find { |f| f[:type] == 'price_range' }
        expect(price_filter[:min]).to eq(4.99)
        expect(price_filter[:max]).to eq(199.0)
      end
    end

    it 'returns sort options as objects, including manual (sourced from Collection::SORT_ORDERS)' do
      result = provider.filters(scope: store.products, query: 'shirt')
      ids = result.sort_options.map { |o| o[:id] }
      expect(ids).to include('price', '-price', 'manual')
    end

    it 'returns total count' do
      result = provider.filters(scope: store.products, query: 'shirt')
      expect(result.total_count).to eq(2)
    end

    it 'requests facets from Meilisearch' do
      expect(mock_index).to receive(:search).with(anything, hash_including(:facets))
      provider.filters(scope: store.products, query: 'shirt')
    end

    # A catalog buyer must not learn how many products outside their catalog
    # match a filter, nor what those products cost.
    context 'for a buyer narrowed to a catalog' do
      it 'counts, facets and prices only the documents that list the catalog' do
        buyer = catalog_buyer
        expect(mock_index).to receive(:search).with('', satisfy { |params|
          params[:filter].include?("catalog_ids IN ['#{catalog.prefixed_id}']") && params[:filter].include?('price >= 10')
        }).and_return(ms_response)

        provider_for(buyer).filters(scope: store.products, filters: { 'price_gte' => '10' })
      end

      it 'narrows every query of a disjunctive option facet' do
        color = Spree::OptionType.create!(name: 'color', label: 'Color', kind: 'color_swatch', filterable: true)
        size = Spree::OptionType.create!(name: 'option-type-2', label: 'Option Type 2', filterable: true)
        red = Spree::OptionValue.create!(name: 'option-value-2', label: 'Option Value 2', option_type: color)
        small = Spree::OptionValue.create!(name: 'option-value-3', label: 'Option Value 3', option_type: size)
        allow(mock_client).to receive(:multi_search).and_return(
          'results' => Array.new(3) { { 'hits' => [], 'totalHits' => 0, 'facetDistribution' => {} } }
        )

        provider_for(catalog_buyer).filters(scope: store.products,
                                            filters: { 'with_option_value_ids' => [red.prefixed_id, small.prefixed_id] })

        expect(mock_client).to have_received(:multi_search).with(satisfy { |queries|
          queries.size == 3 && queries.all? { |query| query[:filter].include?("catalog_ids IN ['#{catalog.prefixed_id}']") }
        })
      end

      it 'does not ask for a facet of the catalogs' do
        expect(mock_index).to receive(:search).with('', satisfy { |params| params[:facets].exclude?('catalog_ids') }).and_return(ms_response)

        provider_for(catalog_buyer).filters(scope: store.products)
      end
    end

    it 'leaves the catalogs out for a buyer no catalog narrows' do
      expect(mock_index).to receive(:search).with('', satisfy { |params| catalog_conditions(params).empty? }).and_return(ms_response)

      provider.filters(scope: store.products)
    end

    # The filters endpoint names its page with a record, and the index has to
    # count that page rather than the whole store.
    it 'counts a category page' do
      category = Spree::Category.create!(name: 'Category 4')

      expect(mock_index).to receive(:search).
        with('', satisfy { |params| params[:filter].include?("category_ids = '#{category.prefixed_id}'") }).and_return(ms_response)

      provider.filters(scope: store.products, filters: { '_category' => category })
    end

    it 'counts a collection page' do
      collection = Spree::Collection.create!(name: 'Collection 2', store: store)

      expect(mock_index).to receive(:search).
        with('', satisfy { |params| params[:filter].include?("collection_ids = '#{collection.prefixed_id}'") }).and_return(ms_response)

      provider.filters(scope: store.products, filters: { '_collection' => collection })
    end

    it 'ignores a page that is not a record' do
      expect(mock_index).to receive(:search).
        with('', satisfy { |params| params[:filter].none? { |condition| condition.include?('category_ids') } }).and_return(ms_response)

      provider.filters(scope: store.products, filters: { '_category' => 'ctg_anything' })
    end

    context 'with option type facets' do
      let(:color_type) { Spree::OptionType.create!(name: 'color', label: 'Color', kind: 'color_swatch', filterable: true) }
      let(:red_value) { Spree::OptionValue.create!(option_type: color_type, name: 'red', label: 'Red', color_code: '#FF0000') }
      let(:blue_value) { Spree::OptionValue.create!(option_type: color_type, name: 'blue', label: 'Blue', color_code: '#0000FF') }

      let(:ms_response) do
        {
          'hits' => [],
          'totalHits' => 1,
          'processingTimeMs' => 1,
          'facetDistribution' => {
            'option_value_ids' => {
              red_value.prefixed_id => 3,
              blue_value.prefixed_id => 1
            }
          }
        }
      end

      it 'includes kind on option type filters' do
        result = provider.filters(scope: store.products, query: '')
        color_filter = result.filters.find { |f| f[:name] == 'color' }

        expect(color_filter).to be_present
        expect(color_filter[:kind]).to eq('color_swatch')
      end

      # A type a seller added stays out of the filters until staff turn it on.
      it 'leaves out an option type that is not filterable' do
        color_type.update!(filterable: false)

        result = provider.filters(scope: store.products, query: '')

        expect(result.filters.find { |f| f[:name] == 'color' }).to be_nil
      end

      it 'includes color_code on option values' do
        result = provider.filters(scope: store.products, query: '')
        color_filter = result.filters.find { |f| f[:name] == 'color' }
        red_option = color_filter[:options].find { |o| o[:name] == 'red' }

        expect(red_option[:color_code]).to eq('#FF0000')
      end

      it 'includes image_url as nil when no image attached' do
        result = provider.filters(scope: store.products, query: '')
        color_filter = result.filters.find { |f| f[:name] == 'color' }
        red_option = color_filter[:options].find { |o| o[:name] == 'red' }

        expect(red_option[:image_url]).to be_nil
      end

      it 'sends a multi-search with a facet-only query per selected option type' do
        expect(mock_client).to receive(:multi_search) do |queries|
          expect(queries.size).to eq(2)
          expect(queries).to all(include(:index_uid))
          expect(queries.last).to include(hits_per_page: 0, facets: ['option_value_ids'])
          { 'results' => [ms_response, ms_response] }
        end

        result = provider.filters(scope: store.products, filters: { 'with_option_value_ids' => [red_value.prefixed_id] })
        expect(result.filters.find { |f| f[:name] == 'color' }).to be_present
      end

      context 'when the shopper asks for stock' do
        let(:ms_response) do
          super().merge('facetDistribution' => {
                          'option_value_ids' => { red_value.prefixed_id => 3, blue_value.prefixed_id => 1 },
                          'in_stock_option_value_ids' => { red_value.prefixed_id => 2 }
                        })
        end

        it 'counts option values through the in-stock variants' do
          result = provider.filters(scope: store.products, query: '', filters: { 'in_stock' => '1' })
          color_filter = result.filters.find { |f| f[:name] == 'color' }

          expect(color_filter[:options].to_h { |o| [o[:name], o[:count]] }).to eq('red' => 2)
        end
      end
    end

    context 'when Meilisearch API fails' do
      before do
        error = ::Meilisearch::ApiError.new(500, 'internal error', 'internal')
        allow(mock_index).to receive(:search).and_raise(error)
      end

      it 'returns empty FiltersResult' do
        result = provider.filters(scope: store.products, query: 'shirt')
        expect(result.filters).to eq([])
        expect(result.total_count).to eq(0)
      end
    end

    context 'when the store has no index yet' do
      let(:index_not_found) do
        Meilisearch::ApiError.new(
          404, 'Not Found',
          { 'code' => 'index_not_found', 'message' => "Inside `.queries[0]`: Index `#{store.code}_products` not found." }
        )
      end
      let(:option_value) do
        Spree::OptionValue.create!(
          option_type: Spree::OptionType.create!(name: 'option-type-3', label: 'Option Type 3'),
          name: 'option-value-6',
          label: 'Option Value 6'
        )
      end

      before do
        allow(mock_index).to receive(:search).and_raise(index_not_found)
        allow(mock_client).to receive(:multi_search).and_raise(index_not_found)
      end

      it 'returns an empty FiltersResult without reporting an error' do
        expect(Rails.error).not_to receive(:report)

        result = provider.filters(scope: store.products, query: 'shirt')
        expect(result.filters).to eq([])
        expect(result.total_count).to eq(0)
        expect(result.sort_options).to be_present
      end

      it 'returns an empty FiltersResult for an option filter without reporting an error' do
        expect(Rails.error).not_to receive(:report)

        result = provider.filters(scope: store.products, filters: { 'with_option_value_ids' => [option_value.prefixed_id] })
        expect(result.filters).to eq([])
        expect(result.total_count).to eq(0)
      end
    end

    # default_sort comes from the collection's sort_order (a collection PLP page),
    # rendered in API format; it falls back to 'manual' with no collection.
    context 'default_sort' do
      it 'defaults to manual when no collection is provided' do
        result = provider.filters(scope: store.products, query: 'shirt')
        expect(result.default_sort).to eq('manual')
      end

      it "reflects the collection's sort_order (space format rendered as API format)" do
        collection = Spree::Collection.create!(name: 'Collection 3', sort_order: 'price asc')

        result = provider.filters(scope: store.products, filters: { '_collection' => collection })
        expect(result.default_sort).to eq('price')
      end

      it 'stays manual for a manual-sorted collection' do
        collection = Spree::Collection.create!(name: 'Collection 4', sort_order: 'manual')

        result = provider.filters(scope: store.products, filters: { '_collection' => collection })
        expect(result.default_sort).to eq('manual')
      end
    end
  end

  describe '#index' do
    it 'adds documents to Meilisearch index with id as primary key' do
      expect(mock_index).to receive(:add_documents).with(
        array_including(hash_including(product_id: product_1.prefixed_id, name: 'Blue Shirt')),
        'id'
      )
      provider.index(product_1)
    end

    it 'uses ProductPresenter to serialize' do
      docs = [{ id: 'prod_abc_en_USD', product_id: 'prod_abc' }]
      presenter = instance_double(SpreeMeilisearch::ProductPresenter, call: docs)
      allow(SpreeMeilisearch::ProductPresenter).to receive(:new).with(product_1, store).and_return(presenter)
      expect(mock_index).to receive(:add_documents).with(docs, 'id')
      provider.index(product_1)
    end

    it 'deletes the product existing docs before adding (purges stale membership docs)' do
      expect(mock_index).to receive(:delete_documents).with(filter: "product_id = '#{product_1.prefixed_id}'").ordered
      expect(mock_index).to receive(:add_documents).ordered
      provider.index(product_1)
    end
  end

  describe 'index settings on product writes' do
    include ActiveSupport::Testing::TimeHelpers

    let(:cache) { ActiveSupport::Cache::MemoryStore.new }
    let(:settings_task) { instance_double(Meilisearch::Models::Task, uid: 7, await: nil, succeeded?: true) }

    def tasks_with_status(status)
      { 'results' => [{ 'uid' => 7, 'status' => status }] }
    end

    before do
      allow(Rails).to receive(:cache).and_return(cache)
      allow(mock_client).to receive(:tasks).and_return(tasks_with_status('failed'))
      allow(mock_index).to receive(:add_documents)
      %i[update_filterable_attributes update_sortable_attributes update_searchable_attributes update_distinct_attribute].each do |update|
        allow(mock_index).to receive(update).and_return(settings_task)
      end
    end

    it 'pushes the settings once per index across provider instances' do
      described_class.new(store).index(product_1)
      described_class.new(store).index(product_2)

      expect(mock_index).to have_received(:update_filterable_attributes).once
      expect(mock_index).to have_received(:update_distinct_attribute).once
    end

    it 'polls settings tasks every 250ms instead of the client default' do
      provider.index(product_1)

      expect(settings_task).to have_received(:await).with(5_000, 250).exactly(4).times
    end

    it 'pushes again when the settings change' do
      described_class.new(store).index(product_1)
      create_custom_field_definition(label: 'Title', searchable: true, sortable: true, key: 'label')
      described_class.new(store).index(product_2)

      expect(mock_index).to have_received(:update_filterable_attributes).twice
    end

    it 'pushes again when the settings change back to an earlier state' do
      described_class.new(store).index(product_1)
      definition = create_custom_field_definition(label: 'Title', searchable: true, sortable: true, key: 'label')
      described_class.new(store).index(product_2)
      definition.destroy
      described_class.new(store).index(product_1)

      expect(mock_index).to have_received(:update_filterable_attributes).exactly(3).times
    end

    it 'pushes again after the remembered push expires' do
      described_class.new(store).index(product_1)
      travel_to(described_class::SETTINGS_CACHE_TTL.from_now + 1.minute) do
        described_class.new(store).index(product_2)
      end

      expect(mock_index).to have_received(:update_filterable_attributes).twice
    end

    it 'pushes again when a settings task did not succeed' do
      allow(settings_task).to receive(:succeeded?).and_return(false)

      described_class.new(store).index(product_1)
      described_class.new(store).index(product_2)

      expect(mock_index).to have_received(:update_filterable_attributes).twice
    end

    it 'pushes again when an update returned no task' do
      allow(mock_index).to receive(:update_distinct_attribute).and_return(nil)

      described_class.new(store).index(product_1)
      described_class.new(store).index(product_2)

      expect(mock_index).to have_received(:update_filterable_attributes).twice
    end

    it 'pushes again when awaiting a settings task raised and the task failed' do
      allow(settings_task).to receive(:await).and_raise(Meilisearch::ApiError.new(429, 'Too Many Requests', '{}'))

      expect { described_class.new(store).index(product_1) }.to raise_error(Meilisearch::ApiError)
      allow(settings_task).to receive(:await).and_return(nil)
      described_class.new(store).index(product_2)

      expect(mock_index).to have_received(:update_filterable_attributes).twice
    end

    it 'does not push again when awaiting a settings task raised but the task is still queued' do
      allow(settings_task).to receive(:await).and_raise(Meilisearch::ApiError.new(429, 'Too Many Requests', '{}'))
      allow(mock_client).to receive(:tasks).and_return(tasks_with_status('enqueued'))

      expect { described_class.new(store).index(product_1) }.to raise_error(Meilisearch::ApiError)
      described_class.new(store).index(product_2)

      expect(mock_index).to have_received(:update_filterable_attributes).once
    end

    it 'forgets the remembered push when a later explicit push raises' do
      described_class.new(store).index(product_1)
      allow(settings_task).to receive(:await).and_raise(Meilisearch::ApiError.new(429, 'Too Many Requests', '{}'))
      expect { described_class.new(store).ensure_index_settings! }.to raise_error(Meilisearch::ApiError)
      allow(settings_task).to receive(:await).and_return(nil)
      described_class.new(store).index(product_2)

      expect(mock_index).to have_received(:update_filterable_attributes).exactly(3).times
    end

    it 'keeps each store index separate' do
      other_store = spree_stores(:other)
      described_class.new(store).index(product_1)
      described_class.new(other_store).index(product_1)

      expect(mock_index).to have_received(:update_filterable_attributes).twice
    end

    it 'still pushes on every explicit ensure_index_settings! call' do
      2.times { described_class.new(store).ensure_index_settings! }

      expect(mock_index).to have_received(:update_filterable_attributes).twice
    end

    context 'when waiting for the settings tasks times out under a Meilisearch backlog' do
      before do
        allow(settings_task).to receive(:await).and_raise(Meilisearch::TimeoutError)
        allow(mock_client).to receive(:tasks).and_return(tasks_with_status('enqueued'))
      end

      it 'still writes the documents instead of failing the job' do
        expect { described_class.new(store).index(product_1) }.not_to raise_error

        expect(mock_index).to have_received(:add_documents)
      end

      it 'does not queue the same settings again while they are still queued' do
        3.times { described_class.new(store).index(product_1) }

        expect(mock_index).to have_received(:update_filterable_attributes).once
        expect(mock_client).to have_received(:tasks).with(uids: [7, 7, 7, 7]).twice
      end

      it 'remembers the settings as applied once the queued tasks succeeded' do
        described_class.new(store).index(product_1)
        allow(mock_client).to receive(:tasks).and_return(tasks_with_status('succeeded'))
        2.times { described_class.new(store).index(product_2) }

        expect(mock_index).to have_received(:update_filterable_attributes).once
        expect(mock_client).to have_received(:tasks).once
      end

      it 'pushes again once a queued task failed' do
        described_class.new(store).index(product_1)
        allow(mock_client).to receive(:tasks).and_return(tasks_with_status('failed'))
        described_class.new(store).index(product_2)

        expect(mock_index).to have_received(:update_filterable_attributes).twice
      end

      it 'neither fails the job nor pushes again when Meilisearch is too busy to report the tasks' do
        described_class.new(store).index(product_1)
        allow(mock_client).to receive(:tasks).and_raise(Meilisearch::ApiError.new(429, 'Too Many Requests', '{}'))

        expect { described_class.new(store).index(product_2) }.not_to raise_error
        expect(mock_index).to have_received(:update_filterable_attributes).once
        expect(mock_index).to have_received(:add_documents).twice
      end

      it 'pushes again once the queued tasks are gone' do
        described_class.new(store).index(product_1)
        allow(mock_client).to receive(:tasks).and_return({ 'results' => [] })
        described_class.new(store).index(product_2)

        expect(mock_index).to have_received(:update_filterable_attributes).twice
      end

      it 'pushes the new settings when they changed while a push was queued' do
        described_class.new(store).index(product_1)
        create(:custom_field_definition, :short_text_field, :searchable, :sortable, namespace: 'custom', key: 'label')
        described_class.new(store).index(product_2)

        expect(mock_index).to have_received(:update_filterable_attributes).twice
      end

      it 'counts a timeout checking the queued tasks as still queued' do
        described_class.new(store).index(product_1)
        allow(mock_client).to receive(:tasks).and_raise(Meilisearch::TimeoutError)

        expect { described_class.new(store).index(product_2) }.not_to raise_error
        expect(mock_index).to have_received(:update_filterable_attributes).once
      end

      it 'still raises from an explicit ensure_index_settings! call' do
        expect { described_class.new(store).ensure_index_settings! }.to raise_error(Meilisearch::TimeoutError)
      end
    end

    context 'when queueing the settings fails' do
      before do
        allow(mock_index).to receive(:update_sortable_attributes).and_raise(Meilisearch::TimeoutError)
      end

      it 'fails the job so it retries, without writing the documents' do
        expect { described_class.new(store).index(product_1) }.to raise_error(Meilisearch::TimeoutError)
        expect(mock_index).not_to have_received(:add_documents)
      end

      it 'pushes again on the retry' do
        expect { described_class.new(store).index(product_1) }.to raise_error(Meilisearch::TimeoutError)
        allow(mock_index).to receive(:update_sortable_attributes).and_return(settings_task)
        described_class.new(store).index(product_1)

        expect(mock_index).to have_received(:update_filterable_attributes).twice
      end

      it 'forgets an earlier record that no longer describes the index' do
        allow(settings_task).to receive(:await).and_raise(Meilisearch::TimeoutError)
        allow(mock_index).to receive(:update_sortable_attributes).and_return(settings_task)
        described_class.new(store).index(product_1)
        allow(mock_index).to receive(:update_sortable_attributes).and_raise(Meilisearch::TimeoutError)

        expect { described_class.new(store).ensure_index_settings! }.to raise_error(Meilisearch::TimeoutError)
        expect(cache.read(provider.send(:index_settings_pending_cache_key))).to be_nil
      end
    end
  end

  describe '#remove' do
    it 'deletes all locale/currency variants by product_id filter' do
      expect(mock_index).to receive(:delete_documents).with(filter: "product_id = '#{product_1.prefixed_id}'")
      provider.remove(product_1)
    end
  end

  describe '#remove_by_id' do
    it 'deletes all documents by product_id filter' do
      expect(mock_index).to receive(:delete_documents).with(filter: "product_id = 'prod_abc'")
      provider.remove_by_id('prod_abc')
    end

    it 'ignores 404 errors' do
      error = ::Meilisearch::ApiError.new(404, 'not found', 'document_not_found')
      allow(mock_index).to receive(:delete_documents).and_raise(error)
      expect { provider.remove_by_id('prod_abc') }.not_to raise_error
    end
  end

  describe '#reindex' do
    it 'indexes all products in batches' do
      expect(mock_index).to receive(:add_documents).at_least(:once)
      provider.reindex(store.products)
    end

    it 'clears the index before a full (unscoped) reindex' do
      expect(mock_index).to receive(:delete_all_documents)
      allow(mock_index).to receive(:add_documents)
      provider.reindex
    end

    it 'does not clear the index for a scoped reindex' do
      expect(mock_index).not_to receive(:delete_all_documents)
      allow(mock_index).to receive(:add_documents)
      provider.reindex(store.products)
    end
  end

  describe '#ensure_index_settings!' do
    it 'declares grouping_id and seller_id filterable, position sortable, and product_id distinct' do
      expect(mock_index).to receive(:update_filterable_attributes).with(include('grouping_id', 'seller_id'))
      expect(mock_index).to receive(:update_sortable_attributes).with(include('position'))
      expect(mock_index).to receive(:update_distinct_attribute).with('product_id')
      allow(mock_index).to receive(:update_searchable_attributes)

      provider.ensure_index_settings!
    end
  end

  describe 'custom_field searchable / sortable settings' do
    let!(:definition) { create_custom_field_definition(label: 'Title', searchable: true, sortable: true, key: 'label') }

    it 'includes cf_* in searchable and sortable attributes' do
      expect(provider.send(:searchable_attributes)).to include('cf_custom_label')
      expect(provider.send(:sortable_attributes)).to include('cf_custom_label')
    end

    it 'includes cf_* in filterable attributes but not in requested facets' do
      expect(provider.send(:filterable_attributes)).to include('cf_custom_label')
      expect(provider.send(:facet_attributes)).not_to include('cf_custom_label')
    end

    it 'keeps admin-only definitions out of the index settings, whatever audience built the provider' do
      create_custom_field_definition(
        field_type: 'Spree::CustomFields::Number',
        label: 'Priority',
        storefront_visible: false,
        searchable: true,
        sortable: true,
        namespace: 'internal',
        key: 'margin'
      )
      back_office = described_class.new(store, audience: nil)

      expect(back_office.send(:searchable_attributes)).not_to include('cf_internal_margin')
      expect(back_office.send(:sortable_attributes)).not_to include('cf_internal_margin')
      expect(back_office.send(:filterable_attributes)).not_to include('cf_internal_margin')
    end

    it 'maps the available_on sorts to the listing date in opposite orders, tie-broken by creation date' do
      expect(provider.send(:sort_mapping, 'available_on')).to eq(['listing_date:asc', 'created_at:asc'])
      expect(provider.send(:sort_mapping, '-available_on')).to eq(['listing_date:desc', 'created_at:desc'])
      expect(provider.send(:sortable_attributes)).to include('listing_date')
    end

    it 'maps cf_* sort params without namespace resolution' do
      expect(provider.send(:sort_mapping, 'cf_custom_label')).to eq(['cf_custom_label:asc'])
      expect(provider.send(:sort_mapping, '-cf_custom_label')).to eq(['cf_custom_label:desc'])
    end
  end

  describe 'custom_field filter conditions' do
    let!(:label) { create_custom_field_definition(label: 'Title', searchable: true, key: 'label') }
    let!(:weight) do
      create_custom_field_definition(
        field_type: 'Spree::CustomFields::Number',
        label: 'Priority',
        sortable: true,
        key: 'weight'
      )
    end

    it 'builds equality conditions for text custom_fields' do
      expect(provider.send(:build_filter_condition, 'cf_custom_label_eq', 'wool')).to eq("cf_custom_label = 'wool'")
      expect(provider.send(:build_filter_condition, 'cf_custom_label_not_eq', 'wool')).to eq("cf_custom_label != 'wool'")
    end

    it 'escapes quotes and backslashes in text values' do
      expect(provider.send(:build_filter_condition, 'cf_custom_label_eq', "o'brien\\x")).to eq("cf_custom_label = 'o\\'brien\\\\x'")
    end

    it 'builds range conditions for number custom_fields' do
      expect(provider.send(:build_filter_condition, 'cf_custom_weight_gteq', '3.5')).to eq('cf_custom_weight >= 3.5')
      expect(provider.send(:build_filter_condition, 'cf_custom_weight_lt', '10')).to eq('cf_custom_weight < 10.0')
    end

    it 'builds EXISTS conditions for present and blank' do
      expect(provider.send(:build_filter_condition, 'cf_custom_label_present', '1')).to eq('cf_custom_label EXISTS')
      expect(provider.send(:build_filter_condition, 'cf_custom_label_blank', '1')).to eq('cf_custom_label NOT EXISTS')
    end

    it 'compares dates as normalized ISO 8601 strings' do
      create_custom_field_definition(
        field_type: 'Spree::CustomFields::DateTime',
        label: 'Pickup at',
        sortable: true,
        key: 'launch'
      )

      expect(provider.send(:build_filter_condition, 'cf_custom_launch_gteq', '2026-10-12T10:00:00+02:00')).
        to eq("cf_custom_launch >= '2026-10-12T08:00:00Z'")
      expect(provider.send(:build_filter_condition, 'cf_custom_launch_lt', 'soon')).to be_nil
      expect(provider.send(:build_filter_condition, 'cf_custom_launch_present', '1')).to eq('cf_custom_launch EXISTS')
      expect(provider.send(:build_filter_condition, 'cf_custom_launch_eq', '2026-10-12')).
        to eq("cf_custom_launch >= '2026-10-12T00:00:00Z' AND cf_custom_launch < '2026-10-13T00:00:00Z'")
    end

    it 'builds IN conditions for choices' do
      create_custom_field_definition(
        field_type: 'Spree::CustomFields::Choice',
        label: 'Zone',
        validations: { choices: [{ value: 'a', label: 'Zone A' }, { value: 'b', label: 'Zone B' }, { value: 'c', label: 'Zone C' }], multiple: true },
        searchable: true,
        key: 'zones'
      )

      expect(provider.send(:build_filter_condition, 'cf_custom_zones_in', %w[a b])).to eq("cf_custom_zones IN ['a', 'b']")
      expect(provider.send(:build_filter_condition, 'cf_custom_zones_eq', 'a')).to eq("cf_custom_zones = 'a'")
      expect(provider.send(:build_filter_condition, 'cf_custom_zones_not_in', %w[a])).to eq("cf_custom_zones EXISTS AND cf_custom_zones NOT IN ['a']")
    end

    it 'ignores substring predicates Meilisearch cannot filter on' do
      expect(provider.send(:build_filter_condition, 'cf_custom_label_cont', 'wool')).to be_nil
    end

    it 'ignores non-numeric values on number predicates' do
      expect(provider.send(:build_filter_condition, 'cf_custom_weight_gteq', 'abc')).to be_nil
    end

    it 'ignores unknown cf_ keys' do
      expect(provider.send(:build_filter_condition, 'cf_bogus_field_eq', 'x')).to be_nil
    end

    it 'passes custom_field conditions through to the Meilisearch query' do
      ms_response = { 'hits' => [], 'totalHits' => 0, 'facetDistribution' => {} }
      expect(mock_index).to receive(:search).with(anything, hash_including(
        filter: include('cf_custom_weight >= 3.5')
      )).and_return(ms_response)

      provider.search_and_filter(scope: store.products, filters: { 'cf_custom_weight_gteq' => '3.5' })
    end
  end
end
