require 'spec_helper'
require 'meilisearch'

# Integration tests that run against a real Meilisearch instance.
# Requires MEILISEARCH_URL to be set (e.g. http://localhost:7700).
# In CI, Meilisearch runs as a service container.
# Locally: `brew install meilisearch && meilisearch`
#
# Run with: bundle exec rspec spec/requests/spree_meilisearch/search_integration_spec.rb
RSpec.describe 'Meilisearch Integration', type: :controller, if: ENV['MEILISEARCH_URL'].present? do
  controller(Spree::Api::V3::Store::ProductsController) {}

  include_context 'API v3 Store'

  before(:all) { WebMock.allow_net_connect!(allow_localhost: true) }
  after(:all) { WebMock.disable_net_connect! }

  let(:provider) { SpreeMeilisearch::SearchProvider.new(store) }
  let(:index_name) { "#{store.code}_products" }

  # The index is compared as a whole, so the store sells only what is made here.
  let!(:stock_location) do
    Spree::StockLocation.create!(name: 'Warehouse', store: store, backorderable_default: true, propagate_all_variants: true)
  end

  def create_product(name, price: 19.99, published_at: nil, unpublished_at: nil, **attributes)
    Spree::Product.create!(name: name, store: store, status: 'active', **attributes).tap do |product|
      # The provider reads the legacy columns as well as the publication.
      product.update_columns(available_on: published_at, discontinue_on: unpublished_at)
      product.default_variant.set_price('USD', price)
      product.product_publications.destroy_all
      product.product_publications.create!(
        channel: store.default_channel,
        published_at: published_at,
        unpublished_at: unpublished_at
      )
    end
  end

  def published_category(name)
    Spree::Category.create!(name: name).tap do |category|
      store.default_channel.publish_records(Spree::Category, category.id)
    end
  end

  # Categories
  let(:clothing_category) { published_category('Clothing') }
  let(:shoes_category) { published_category('Shoes') }

  # Option types
  let(:color_option) { Spree::OptionType.create!(name: 'color', label: 'Color', filterable: true) }
  let(:size_option) { Spree::OptionType.create!(name: 'size', label: 'Size', filterable: true) }
  let(:red) { Spree::OptionValue.create!(option_type: color_option, name: 'red', label: 'Red') }
  let(:blue) { Spree::OptionValue.create!(option_type: color_option, name: 'blue', label: 'Blue') }
  let(:small) { Spree::OptionValue.create!(option_type: size_option, name: 'small', label: 'S') }
  let(:large) { Spree::OptionValue.create!(option_type: size_option, name: 'large', label: 'L') }

  # create_product seeds an option-less placeholder default variant with a price
  # of its own. Once real option variants exist that placeholder is meaningless
  # (import/admin flows delete it), so drop it and re-point the default — otherwise
  # the product's price resolves to the placeholder's price, not the variant's.
  def make_default_variant(product, variant)
    product.update!(default_variant_id: variant.id)
    product.variants.where.missing(:option_value_variants).destroy_all
    product.reload
  end

  # Products with different attributes
  let!(:cheap_red_shirt) do
    p = create_product('Red Cotton Shirt', categories: [clothing_category])
    p.option_types << color_option
    p.option_types << size_option
    v = Spree::Variant.create!(
      sku: 'SKU-1',
      prices: [{ currency: 'USD', amount: 19.99 }],
      product: p,
      option_values: [red, small]
    )
    v.prices.find_or_create_by!(currency: 'USD').update!(amount: 19.99)
    make_default_variant(p, v)
    p
  end

  let!(:expensive_blue_shirt) do
    p = create_product('Blue Silk Shirt', categories: [clothing_category])
    p.option_types << color_option
    v = Spree::Variant.create!(
      sku: 'SKU-2',
      prices: [{ currency: 'USD', amount: 19.99 }],
      product: p,
      option_values: [blue, large]
    )
    v.prices.find_or_create_by!(currency: 'USD').update!(amount: 89.99)
    make_default_variant(p, v)
    p
  end

  let!(:blue_shoes) do
    p = create_product('Blue Running Shoes', categories: [shoes_category])
    p.option_types << color_option
    p.option_types << size_option
    v = Spree::Variant.create!(
      sku: 'SKU-3',
      prices: [{ currency: 'USD', amount: 19.99 }],
      product: p,
      option_values: [blue, small]
    )
    v.prices.find_or_create_by!(currency: 'USD').update!(amount: 129.99)
    make_default_variant(p, v)
    p
  end

  let!(:draft_product) { create_product('Draft Hat', status: 'draft') }

  let!(:future_product) do
    create_product('Future Coat', published_at: 2.weeks.from_now, price: 99.99)
  end

  let!(:discontinued_product) do
    create_product('Old Jacket', unpublished_at: 2.days.ago, price: 49.99)
  end

  before do
    request.headers['X-Spree-Api-Key'] = api_key.token
    allow(Spree).to receive(:search_provider).and_return('SpreeMeilisearch::SearchProvider')

    provider.reindex(store.products)
    wait_for_meilisearch_indexing!
  end

  after do
    client = ::Meilisearch::Client.new(ENV['MEILISEARCH_URL'])
    client.delete_index(index_name) rescue nil
    allow(Spree).to receive(:search_provider).and_call_original
  end

  describe 'text search' do
    it 'finds products by name' do
      get :index, params: { q: { search: 'shirt' } }

      expect(response).to have_http_status(:ok)
      names = json_response['data'].map { |p| p['name'] }
      expect(names).to include('Red Cotton Shirt', 'Blue Silk Shirt')
      expect(names).not_to include('Blue Running Shoes')
    end

    it 'finds products with typo tolerance' do
      get :index, params: { q: { search: 'shrit' } }

      expect(response).to have_http_status(:ok)
      names = json_response['data'].map { |p| p['name'] }
      expect(names).to include('Red Cotton Shirt')
    end

    it 'finds products by partial match' do
      get :index, params: { q: { search: 'blue' } }

      expect(response).to have_http_status(:ok)
      names = json_response['data'].map { |p| p['name'] }
      expect(names).to include('Blue Silk Shirt', 'Blue Running Shoes')
      expect(names).not_to include('Red Cotton Shirt')
    end
  end

  describe 'filtering by price' do
    it 'filters by minimum price' do
      get :index, params: { q: { price_gte: '50' } }

      expect(response).to have_http_status(:ok)
      names = json_response['data'].map { |p| p['name'] }
      expect(names).to include('Blue Silk Shirt', 'Blue Running Shoes')
      expect(names).not_to include('Red Cotton Shirt')
    end

    it 'filters by maximum price' do
      get :index, params: { q: { price_lte: '50' } }

      expect(response).to have_http_status(:ok)
      names = json_response['data'].map { |p| p['name'] }
      expect(names).to include('Red Cotton Shirt')
      expect(names).not_to include('Blue Silk Shirt', 'Blue Running Shoes')
    end

    it 'filters by price range' do
      get :index, params: { q: { price_gte: '50', price_lte: '100' } }

      expect(response).to have_http_status(:ok)
      names = json_response['data'].map { |p| p['name'] }
      expect(names).to include('Blue Silk Shirt')
      expect(names).not_to include('Red Cotton Shirt', 'Blue Running Shoes')
    end
  end

  describe 'filtering by category' do
    it 'filters by category ID' do
      get :index, params: { q: { in_category: clothing_category.prefixed_id } }

      expect(response).to have_http_status(:ok)
      names = json_response['data'].map { |p| p['name'] }
      expect(names).to include('Red Cotton Shirt', 'Blue Silk Shirt')
      expect(names).not_to include('Blue Running Shoes')
    end
  end

  describe 'filtering by option values' do
    it 'filters by color option value' do
      get :index, params: { q: { with_option_value_ids: [blue.prefixed_id] } }

      expect(response).to have_http_status(:ok)
      names = json_response['data'].map { |p| p['name'] }
      expect(names).to include('Blue Silk Shirt', 'Blue Running Shoes')
      expect(names).not_to include('Red Cotton Shirt')
    end

    it 'filters by size option value' do
      get :index, params: { q: { with_option_value_ids: [small.prefixed_id] } }

      expect(response).to have_http_status(:ok)
      names = json_response['data'].map { |p| p['name'] }
      expect(names).to include('Red Cotton Shirt', 'Blue Running Shoes')
      expect(names).not_to include('Blue Silk Shirt')
    end

    # The document is per product, so a naive union of its variants' option
    # values answers "blue AND large" for a product selling a blue small
    # beside a red large. This must agree with Spree::Product
    # .with_option_value_ids, or a store's results change meaning when the
    # operator installs the search gem.
    context 'across two option types' do
      let!(:two_variant_shirt) do
        p = create_product('Mixed Option Shirt', categories: [clothing_category])
        p.option_types << color_option
        p.option_types << size_option
        first = Spree::Variant.create!(
          sku: 'SKU-4',
          prices: [{ currency: 'USD', amount: 19.99 }],
          product: p,
          option_values: [blue, small]
        )
        first.prices.find_or_create_by!(currency: 'USD').update!(amount: 29.99)
        second = Spree::Variant.create!(
          sku: 'SKU-5',
          prices: [{ currency: 'USD', amount: 19.99 }],
          product: p,
          option_values: [red, large]
        )
        second.prices.find_or_create_by!(currency: 'USD').update!(amount: 29.99)
        p.update!(default_variant_id: first.id)
        p.variants.where.missing(:option_value_variants).destroy_all
        p.reload
      end

      before do
        provider.reindex(store.products)
        wait_for_meilisearch_indexing!
      end

      it 'requires one variant to carry both values' do
        get :index, params: { q: { with_option_value_ids: [blue.prefixed_id, large.prefixed_id] } }

        expect(response).to have_http_status(:ok)
        names = json_response['data'].map { |p| p['name'] }
        expect(names).not_to include('Mixed Option Shirt')
        expect(names).to include('Blue Silk Shirt')
      end

      it 'matches when one variant carries both' do
        get :index, params: { q: { with_option_value_ids: [blue.prefixed_id, small.prefixed_id] } }

        expect(response).to have_http_status(:ok)
        names = json_response['data'].map { |p| p['name'] }
        expect(names).to include('Mixed Option Shirt')
      end

      it 'still ORs within one option type' do
        get :index, params: { q: { with_option_value_ids: [blue.prefixed_id, red.prefixed_id] } }

        expect(response).to have_http_status(:ok)
        names = json_response['data'].map { |p| p['name'] }
        expect(names).to include('Mixed Option Shirt')
      end

      # Every pair holding on some variant is not the same as one variant
      # holding them all, so a third axis has to be checked as a whole rather
      # than as its pairs.
      context 'with a third option type' do
        let(:condition_option) do
          Spree::OptionType.create!(name: 'condition', label: 'Condition', filterable: true)
        end
        let(:used) { Spree::OptionValue.create!(option_type: condition_option, name: 'used', label: 'Used') }
        let(:brand_new) { Spree::OptionValue.create!(option_type: condition_option, name: 'new', label: 'New') }

        let!(:three_axis_shirt) do
          p = create_product('Three Axis Shirt', categories: [clothing_category])
          [color_option, size_option, condition_option].each { |o| p.option_types << o }
          [[blue, large, used], [blue, small, brand_new], [red, large, brand_new]].each do |values|
            v = Spree::Variant.create!(
              sku: "SKU-#{SecureRandom.hex(3)}",
              prices: [{ currency: 'USD', amount: 19.99 }],
              product: p,
              option_values: values
            )
            v.prices.find_or_create_by!(currency: 'USD').update!(amount: 39.99)
          end
          p.update!(default_variant_id: p.variants.first.id)
          p.variants.where.missing(:option_value_variants).destroy_all
          p.reload
        end

        before do
          provider.reindex(store.products)
          wait_for_meilisearch_indexing!
        end

        it 'rejects a product whose three values only hold pairwise' do
          get :index, params: {
            q: { with_option_value_ids: [blue.prefixed_id, large.prefixed_id, brand_new.prefixed_id] }
          }

          expect(response).to have_http_status(:ok)
          names = json_response['data'].map { |p| p['name'] }
          expect(names).not_to include('Three Axis Shirt')
        end

        it 'matches when one variant carries all three' do
          get :index, params: {
            q: { with_option_value_ids: [blue.prefixed_id, large.prefixed_id, used.prefixed_id] }
          }

          expect(response).to have_http_status(:ok)
          names = json_response['data'].map { |p| p['name'] }
          expect(names).to include('Three Axis Shirt')
        end

        # Past the indexed combination size the index can only pre-filter, so
        # the database has to give the same-variant answer. Lowering the cap
        # below three axes forces the same fixture down that path.
        context 'when the filter is wider than the index covers' do
          before do
            stub_const('SpreeMeilisearch::ProductPresenter::MAX_COMBINATION_AXES', 2)
          end

          it 'still rejects a product whose values only hold across variants' do
            get :index, params: {
              q: { with_option_value_ids: [blue.prefixed_id, large.prefixed_id, brand_new.prefixed_id] }
            }

            expect(response).to have_http_status(:ok)
            names = json_response['data'].map { |p| p['name'] }
            expect(names).not_to include('Three Axis Shirt')
          end

          it 'still matches when one variant carries them all' do
            get :index, params: {
              q: { with_option_value_ids: [blue.prefixed_id, large.prefixed_id, used.prefixed_id] }
            }

            expect(response).to have_http_status(:ok)
            names = json_response['data'].map { |p| p['name'] }
            expect(names).to include('Three Axis Shirt')
          end
        end
      end
    end
  end

  describe 'combined search + filters' do
    it 'searches text and filters by price' do
      get :index, params: { q: { search: 'blue', price_lte: '100' } }

      expect(response).to have_http_status(:ok)
      names = json_response['data'].map { |p| p['name'] }
      expect(names).to include('Blue Silk Shirt')
      expect(names).not_to include('Blue Running Shoes', 'Red Cotton Shirt')
    end

    it 'searches text and filters by category' do
      get :index, params: { q: { search: 'blue', in_category: shoes_category.prefixed_id } }

      expect(response).to have_http_status(:ok)
      names = json_response['data'].map { |p| p['name'] }
      expect(names).to include('Blue Running Shoes')
      expect(names).not_to include('Blue Silk Shirt', 'Red Cotton Shirt')
    end

    it 'searches text and filters by option value' do
      get :index, params: { q: { search: 'shirt', with_option_value_ids: [red.prefixed_id] } }

      expect(response).to have_http_status(:ok)
      names = json_response['data'].map { |p| p['name'] }
      expect(names).to include('Red Cotton Shirt')
      expect(names).not_to include('Blue Silk Shirt')
    end
  end

  describe 'visibility' do
    it 'excludes draft products' do
      get :index

      expect(response).to have_http_status(:ok)
      names = json_response['data'].map { |p| p['name'] }
      expect(names).not_to include('Draft Hat')
    end

    it 'excludes products with a future available_on from both data and count' do
      get :index

      expect(response).to have_http_status(:ok)
      names = json_response['data'].map { |p| p['name'] }
      expect(names).not_to include('Future Coat')
      expect(json_response['meta']['count']).to eq(names.size)
    end

    it 'excludes products discontinued in the past from both data and count' do
      get :index

      expect(response).to have_http_status(:ok)
      names = json_response['data'].map { |p| p['name'] }
      expect(names).not_to include('Old Jacket')
      expect(json_response['meta']['count']).to eq(names.size)
    end
  end

  # Every document lists the catalogs its product is in, so a buyer narrowed
  # to a catalog gets every count from the index alone — the same numbers the
  # database provider gives for the same buyer.
  describe 'a buyer narrowed to a catalog' do
    let(:company) { Spree::Company.create!(name: 'Acme Corp 1', store: store) }
    let(:catalog) { Spree::Catalog.create!(name: 'Wholesale Catalog 1', active: true, store: store) }
    let(:buyer_provider) { SpreeMeilisearch::SearchProvider.new(store).tap { |provider| provider.customer = user } }
    let(:buyer_scope) do
      Spree::Products::ForContext.call(
        store: store, channel: store.default_channel, customer: user,
        base: store.products.available(Time.current, 'USD', include_preorderable: true)
      ).value
    end

    before do
      Spree::CatalogAssignment.create!(catalog: catalog, assignable: company)
      catalog.add_products([cheap_red_shirt.id, blue_shoes.id])
      Spree::CompanyMembership.create!(company: company, customer: user)
      request.headers['Authorization'] = "Bearer #{jwt_token}"

      provider.reindex(store.products)
      wait_for_meilisearch_indexing!
    end

    it 'lists, counts and pages only the catalog products' do
      get :index, params: { limit: 1 }

      expect(response).to have_http_status(:ok)
      expect(json_response['meta']['count']).to eq(2)
      expect(json_response['meta']['pages']).to eq(2)
    end

    it 'counts a filter over the catalog products alone' do
      get :index, params: { q: { search: 'shirt' } }

      expect(json_response['data'].pluck('name')).to eq(['Red Cotton Shirt'])
      expect(json_response['meta']['count']).to eq(1)
    end

    it 'reports the totals and price range the database provider reports' do
      [{}, { 'in_category' => clothing_category.prefixed_id }, { 'price_gte' => '20' }].each do |filters|
        meilisearch = buyer_provider.filters(scope: buyer_scope, filters: filters)
        database = Spree::SearchProvider::Database.new(store).filters(scope: buyer_scope, filters: filters)

        expect(meilisearch.total_count).to eq(database.total_count), "total for #{filters}"
        expect(price_range(meilisearch)).to eq(price_range(database)), "price range for #{filters}"
      end
    end

    it 'reports a category page as the database provider does' do
      filters = { '_category' => clothing_category }
      meilisearch = buyer_provider.filters(scope: buyer_scope.in_category(clothing_category), filters: filters)
      database = Spree::SearchProvider::Database.new(store).filters(scope: buyer_scope.in_category(clothing_category), filters: filters)

      expect(meilisearch.total_count).to eq(1)
      expect(meilisearch.total_count).to eq(database.total_count)
      expect(price_range(meilisearch)).to eq(price_range(database))
    end

    it 'counts only catalog products in each category' do
      facet = buyer_provider.filters(scope: buyer_scope).filters.find { |filter| filter[:type] == 'category' }
      counts = facet[:options].to_h { |option| [option[:id], option[:count]] }

      expect(counts).to include(clothing_category.prefixed_id => 1, shoes_category.prefixed_id => 1)
    end

    it 'stops counting a product once its document has left the catalog' do
      catalog.remove_products([blue_shoes.id])
      provider.reindex(store.products.where(id: blue_shoes.id))
      wait_for_meilisearch_indexing!

      get :index

      expect(json_response['data'].pluck('name')).to eq(['Red Cotton Shirt'])
      expect(json_response['meta']['count']).to eq(1)
    end

    # A catalog with no products only prices, so its buyer sees the whole range.
    it 'counts the whole range for a buyer whose catalog only prices' do
      catalog.remove_products([cheap_red_shirt.id, blue_shoes.id])

      get :index

      expect(json_response['meta']['count']).to eq(3)
    end

    def price_range(result)
      facet = result.filters.find { |filter| filter[:type] == 'price_range' }
      facet && [facet[:min].to_d, facet[:max].to_d]
    end
  end

  describe 'browsing without search query' do
    it 'returns all active, available, non-discontinued products' do
      get :index

      expect(response).to have_http_status(:ok)
      expect(json_response['data'].size).to eq(3)
    end
  end

  describe 'searchable / sortable custom_fields' do
    let!(:label_definition) do
      Spree::CustomFieldDefinition.create!(
        resource_type: 'Spree::Product',
        storefront_visible: true,
        field_type: 'Spree::CustomFields::ShortText',
        label: 'Title',
        searchable: true,
        sortable: true,
        namespace: 'custom',
        key: 'label'
      )
    end
    let!(:weight_definition) do
      Spree::CustomFieldDefinition.create!(
        resource_type: 'Spree::Product',
        storefront_visible: true,
        field_type: 'Spree::CustomFields::Number',
        label: 'Priority',
        sortable: true,
        namespace: 'custom',
        key: 'weight'
      )
    end
    # Product with neither custom_field — exercises missing-attribute sort placement.
    let!(:missing_custom_field_product) do
      create_product('Green Linen Shirt', categories: [clothing_category])
    end

    before do
      cheap_red_shirt.set_custom_field(label_definition, 'Apple')
      expensive_blue_shirt.set_custom_field(label_definition, 'Cherry')
      # blue_shoes left without label custom_field

      cheap_red_shirt.set_custom_field(weight_definition, '10')
      expensive_blue_shirt.set_custom_field(weight_definition, '2')
      blue_shoes.set_custom_field(weight_definition, '3')

      provider.reindex(store.products)
      wait_for_meilisearch_indexing!
    end

    it 'includes custom_field keys in searchable and sortable settings' do
      settings = ::Meilisearch::Client.new(ENV['MEILISEARCH_URL']).index(index_name).get_settings
      expect(settings['searchableAttributes']).to include('cf_custom_label')
      expect(settings['sortableAttributes']).to include('cf_custom_label', 'cf_custom_weight')
    end

    it 'finds products by searchable custom_field value' do
      get :index, params: { q: { search: 'Apple' } }

      expect(response).to have_http_status(:ok)
      names = json_response['data'].map { |p| p['name'] }
      expect(names).to include('Red Cotton Shirt')
      expect(names).not_to include('Blue Silk Shirt')
    end

    it 'sorts by short_text custom_field ascending and descending with missing values last' do
      get :index, params: { sort: 'cf_custom_label' }
      expect(response).to have_http_status(:ok)
      asc_names = json_response['data'].map { |p| p['name'] }
      expect(asc_names.first(2)).to eq(['Red Cotton Shirt', 'Blue Silk Shirt'])
      expect(asc_names.last(2)).to match_array(['Green Linen Shirt', 'Blue Running Shoes'])

      get :index, params: { sort: '-cf_custom_label' }
      expect(response).to have_http_status(:ok)
      desc_names = json_response['data'].map { |p| p['name'] }
      expect(desc_names.first(2)).to eq(['Blue Silk Shirt', 'Red Cotton Shirt'])
      expect(desc_names.last(2)).to match_array(['Green Linen Shirt', 'Blue Running Shoes'])
    end

    it 'sorts by number custom_field numerically' do
      get :index, params: { sort: 'cf_custom_weight' }
      expect(response).to have_http_status(:ok)
      expect(json_response['data'].map { |p| p['name'] }.first(3)).to eq(
        ['Blue Silk Shirt', 'Blue Running Shoes', 'Red Cotton Shirt']
      )

      get :index, params: { sort: '-cf_custom_weight' }
      expect(response).to have_http_status(:ok)
      expect(json_response['data'].map { |p| p['name'] }.first(3)).to eq(
        ['Red Cotton Shirt', 'Blue Running Shoes', 'Blue Silk Shirt']
      )
    end
  end

  describe 'sorting by available_on' do
    before do
      cheap_red_shirt.update_columns(created_at: 3.days.ago)
      expensive_blue_shirt.update_columns(created_at: 1.day.ago)
      blue_shoes.update_columns(created_at: 2.days.ago)
      provider.reindex(store.products)
      wait_for_meilisearch_indexing!
    end

    it 'orders products published with no date by when they were created, in opposite directions' do
      sorted_names = lambda do |sort|
        get :index, params: { sort: sort }
        response.parsed_body['data'].pluck('name') & ['Red Cotton Shirt', 'Blue Running Shoes', 'Blue Silk Shirt']
      end

      expect(sorted_names.call('available_on')).to eq(['Red Cotton Shirt', 'Blue Running Shoes', 'Blue Silk Shirt'])
      expect(sorted_names.call('-available_on')).to eq(['Blue Silk Shirt', 'Blue Running Shoes', 'Red Cotton Shirt'])
    end
  end

  describe 'sorting by a newly sortable custom_field' do
    it 'self-heals when the sort attribute is not yet configured on the index' do
      definition = Spree::CustomFieldDefinition.create!(
        resource_type: 'Spree::Product',
        storefront_visible: true,
        field_type: 'Spree::CustomFields::ShortText',
        label: 'Title',
        sortable: true,
        namespace: 'custom',
        key: 'label'
      )
      cheap_red_shirt.set_custom_field(definition, 'aaa')
      expensive_blue_shirt.set_custom_field(definition, 'zzz')
      provider.reindex(store.products)
      wait_for_meilisearch_indexing!

      # Strip the custom_field from sortable attributes so the next sort request
      # hits invalid_search_sort and must refresh settings + retry.
      client = ::Meilisearch::Client.new(ENV['MEILISEARCH_URL'])
      client.index(index_name).update_sortable_attributes(%w[name price created_at available_on units_sold_count]).await

      get :index, params: { sort: definition.filter_key }

      expect(response).to have_http_status(:ok)
      names = json_response['data'].map { |p| p['name'] }
      expect(names.first).to eq('Red Cotton Shirt')
    end
  end

  describe 'pagination' do
    it 'paginates results' do
      get :index, params: { limit: 2, page: 1 }

      expect(response).to have_http_status(:ok)
      expect(json_response['data'].size).to eq(2)
      expect(json_response['meta']['count']).to be >= 3
    end
  end

  private

  def wait_for_meilisearch_indexing!
    client = ::Meilisearch::Client.new(ENV['MEILISEARCH_URL'])

    # Wait for all tasks to complete (settings + document indexing)
    100.times do
      tasks = client.tasks(index_uids: [index_name], statuses: ['enqueued', 'processing'])
      break if tasks['results'].empty?

      sleep 0.1
    end

    # Extra wait for filterable attribute indexing to apply
    sleep 0.5
  end
end
