require 'spec_helper'

RSpec.describe Spree::Api::V3::Store::ProductsController, type: :controller do
  use_record_fixtures

  render_views

  include_context 'API v3 Store'

  let!(:product) { spree_products(:shirt).tap { |product| product.update!(status: 'active') } }
  let!(:product2) { spree_products(:cap).tap { |product| product.update!(status: 'active') } }
  let!(:draft_product) { spree_products(:belt).tap { |product| product.update!(status: 'draft') } }
  let!(:other_store) { spree_stores(:other) }
  let!(:other_store_product) { spree_products(:elsewhere) }

  before do
    request.headers['X-Spree-Api-Key'] = api_key.token
  end

  after do
    I18n.locale = store.default_locale
  end

  describe 'market availability' do
    let!(:germany) { Spree::Country.by_iso('DE') }
    let!(:europe) do
      Spree::Market.create!(
        default_locale: 'en',
        store: store,
        name: 'Europe',
        currency: 'USD',
        countries: [germany]
      )
    end

    before do
      product.update!(market_availability: 'all_except', market_ids: [europe.prefixed_id])
      request.headers['x-spree-country'] = 'DE'
    end

    it 'leaves the product out of the listing in an excluded market' do
      get :index, as: :json

      ids = json_response['data'].pluck('id')
      expect(ids).to include(product2.prefixed_id)
      expect(ids).not_to include(product.prefixed_id)
    end

    it 'is not found by its own URL there' do
      get :show, params: { id: product.slug }, as: :json

      expect(response).to have_http_status(:not_found)
    end

    it 'is shown in a market that does not exclude it' do
      request.headers['x-spree-country'] = nil
      get :show, params: { id: product.slug }, as: :json

      expect(response).to have_http_status(:ok)
    end
  end

  describe 'seller' do
    let!(:seller) { Spree::Seller.create!(store: store, name: 'Sparks Audio', status: 'approved') }
    let!(:seller_product) { spree_products(:scarf).tap { |product| product.update!(seller: seller, status: 'active') } }

    # Always present so a storefront can group or link by seller without
    # paying for the expand.
    it 'exposes seller_id without an expand' do
      get :show, params: { id: seller_product.slug }, as: :json

      expect(json_response['seller_id']).to eq(seller.prefixed_id)
      expect(json_response).not_to have_key('seller')
    end

    it 'embeds the public profile on expand' do
      get :show, params: { id: seller_product.slug, expand: 'seller' }, as: :json

      expect(json_response['seller']['name']).to eq('Sparks Audio')
      # The storefront never sees how the marketplace runs the seller.
      expect(json_response['seller']).not_to have_key('status')
      expect(json_response['seller']).not_to have_key('tax_remittance')
    end

    it 'leaves seller_id nil on a first-party product' do
      get :show, params: { id: product.slug }, as: :json

      expect(json_response['seller_id']).to be_nil
    end

    # What a product detail page asks for: the seller's policies alongside
    # their profile, in one request.
    it 'reaches the seller’s policies through a nested expand' do
      Spree::Policy.create!(owner: seller, name: 'Returns', body: '<p>Thirty days.</p>')

      get :show, params: { id: seller_product.slug, expand: 'seller.policies' }, as: :json

      expect(json_response['seller']['policies'].pluck('name')).to include('Returns')
    end

    # What a storefront's seller page lists.
    it "lists only the seller's products" do
      get :index, params: { q: { seller_id_eq: seller.prefixed_id } }, as: :json

      expect(json_response['data'].pluck('id')).to contain_exactly(seller_product.prefixed_id)
    end

    it 'lists the products of any seller named in seller_id_in' do
      other_seller = Spree::Seller.create!(name: 'Seller 2', store: store, status: 'approved')
      other_product = spree_products(:gloves).tap { |product| product.update!(seller: other_seller, status: 'active') }

      get :index, params: { q: { seller_id_in: [seller.prefixed_id, other_seller.prefixed_id] } }, as: :json

      expect(json_response['data'].pluck('id')).to contain_exactly(seller_product.prefixed_id, other_product.prefixed_id)
    end
  end

  describe 'catalog narrowing' do
    let(:user) { spree_customers(:jane) }
    let(:company) { Spree::Company.create!(name: 'Acme Corp 1', store: store) }
    let(:catalog) { Spree::Catalog.create!(name: 'Wholesale Catalog 1', active: true, store: store) }

    before do
      Spree::CatalogAssignment.create!(catalog: catalog, assignable: company)
      catalog.add_products([product.id])
    end

    it 'narrows a sole-standing buyer to their effective catalogs' do
      Spree::CompanyMembership.create!(company: company, customer: user)
      request.headers['Authorization'] = "Bearer #{Spree::Api::V3::TestingSupport.generate_jwt(user)}"

      get :index, as: :json

      expect(json_response['data'].map { |row| row['id'] }).to contain_exactly(product.prefixed_id)
    end

    it 'leaves anonymous buyers un-narrowed' do
      get :index, as: :json

      ids = json_response['data'].map { |row| row['id'] }
      expect(ids).to include(product.prefixed_id, product2.prefixed_id)
    end

    it 'hides a catalog-only 404 from show for buyers outside the assortment' do
      Spree::CompanyMembership.create!(company: company, customer: user)
      request.headers['Authorization'] = "Bearer #{Spree::Api::V3::TestingSupport.generate_jwt(user)}"

      get :show, params: { id: product2.slug }, as: :json

      expect(response).to have_http_status(:not_found)
    end
  end

  describe 'filtering by collection' do
    let!(:published) { Spree::Collection.create!(name: 'Collection 1', store: store, channels: [store.default_channel]) }
    let!(:scheduled) { Spree::Collection.create!(name: 'Collection 2', store: store) }

    before do
      store.default_channel.publish_records(Spree::Collection, scheduled.id, published_at: 1.week.from_now)
      Spree::Collections::AddProducts.call(collections: [published, scheduled], products: [product])
    end

    it 'lists the products of a published collection' do
      get :index, params: { q: { in_collection: published.prefixed_id } }, as: :json

      expect(json_response['data'].pluck('id')).to eq([product.prefixed_id])
    end

    it 'ignores collections conditions nested in groupings' do
      get :index, params: { q: { g: { '0' => { collections_id_eq: scheduled.prefixed_id } } } }, as: :json

      expect(json_response['data'].pluck('id')).to include(product2.prefixed_id)
    end

    it 'ignores collections conditions in OR attributes' do
      get :index, params: { q: { name_or_collections_permalink_eq: scheduled.permalink } }, as: :json

      expect(json_response['data'].pluck('id')).to include(product2.prefixed_id)
    end

    it 'ignores collections attributes named in a condition' do
      condition = { a: { '0' => { name: 'collections_permalink' } }, p: 'eq', v: { '0' => { value: scheduled.permalink } } }
      get :index, params: { q: { c: { '0' => condition } } }, as: :json

      expect(json_response['data'].pluck('id')).to include(product2.prefixed_id)
    end

    it 'ignores collections conditions combined with OR' do
      get :index, params: { q: { m: 'or', collections_permalink_eq: scheduled.permalink } }, as: :json

      expect(json_response['data'].pluck('id')).to include(product2.prefixed_id)
    end

    it 'ignores a multiparameter in_collection key' do
      get :index, params: { q: { 'in_collection(1)' => scheduled.prefixed_id } }, as: :json

      expect(json_response['data'].pluck('id')).to include(product2.prefixed_id)
    end

    it 'lists nothing for a collection not yet published' do
      get :index, params: { q: { in_collection: scheduled.prefixed_id } }, as: :json

      expect(json_response['data']).to be_empty
    end
  end

  describe 'filtering by category' do
    let!(:shown) { Spree::Category.create!(name: 'Category 1', store: store, channels: [store.default_channel]) }
    let!(:hidden) { Spree::Category.create!(name: 'Category 2', store: store) }

    before { product.update!(categories: [shown, hidden]) }

    it 'lists nothing for a category not published on the channel' do
      get :index, params: { q: { in_category: hidden.prefixed_id } }, as: :json

      expect(json_response['data']).to be_empty
    end

    it 'keeps only the published categories of an in_categories list' do
      get :index, params: { q: { in_categories: [hidden.prefixed_id] } }, as: :json
      expect(json_response['data']).to be_empty

      get :index, params: { q: { in_categories: [hidden.prefixed_id, shown.prefixed_id] } }, as: :json
      expect(json_response['data'].pluck('id')).to eq([product.prefixed_id])
    end

    it 'leaves unpublished categories out of an expanded product' do
      get :show, params: { id: product.slug, expand: 'categories' }, as: :json

      expect(json_response['categories'].pluck('id')).to eq([shown.prefixed_id])
    end

    it 'matches a predicate on the categories association against published categories only' do
      get :index, params: { q: { categories_id_eq: hidden.prefixed_id } }, as: :json
      expect(json_response['data']).to be_empty

      get :index, params: { q: { categories_name_cont: hidden.name } }, as: :json
      expect(json_response['data']).to be_empty

      get :index, params: { q: { categories_id_eq: shown.prefixed_id } }, as: :json
      expect(json_response['data'].pluck('id')).to eq([product.prefixed_id])

      get :index, params: { q: { name_or_categories_name_cont: hidden.name } }, as: :json
      expect(json_response['data']).to be_empty
    end

    it 'leaves a custom field that happens to be called categories alone' do
      controller.params[:q] = { 'cf_custom_categories_eq' => 'Dogs', 'categories_id_eq' => shown.prefixed_id }

      expect(controller.send(:search_filters).keys).to contain_exactly('cf_custom_categories_eq', 'storefront_categories_id_eq')
    end
  end

  describe 'GET #index' do
    # Leaves two products to list.
    before { Spree::Product.where.not(id: [product, product2]).update_all(status: 'draft') }

    it_behaves_like 'a list without N+1 queries' do
      subject { get :index }
    end

    it 'returns a list of products' do
      get :index

      expect(response).to have_http_status(:ok)
      expect(json_response['data'].size).to eq(2)
    end

    context 'with custom fields in another language' do
      subject { get :index, params: { expand: 'custom_fields' } }

      let(:care) do
        Spree::CustomFieldDefinition.create!(
          namespace: 'custom',
          resource_type: 'Spree::Product',
          storefront_visible: true,
          field_type: 'Spree::CustomFields::LongText',
          store: store,
          key: 'care',
          label: 'Care'
        )
      end
      let(:zone) { create_choice_field('zone', 'Zone') }
      # A second choice field: the choices of both are read in one query.
      let(:shelf) { create_choice_field('shelf', 'Shelf') }

      def create_choice_field(key, label)
        Spree::CustomFieldDefinition.create!(
          store: store, namespace: 'custom', key: key, label: label, field_type: 'Spree::CustomFields::Choice',
          resource_type: 'Spree::Product', storefront_visible: true,
          validations: { choices: %w[a b c].map { |value| { value: value, label: "#{label} #{value.upcase}" } } }
        )
      end

      before do
        configure_supported_locales(store, %w[en de])
        [product, product2].each do |listed|
          listed.set_custom_field(care, 'Machine wash')
          listed.set_custom_field(zone, 'a')
          listed.set_custom_field(shelf, 'b')
        end
        product.custom_fields.find_by(custom_field_definition: care).upsert_translations('de' => { 'value' => 'Maschinenwäsche' })
        care.upsert_translations('de' => { 'label' => 'Pflege' })
        zone.choices.first.upsert_translations('de' => { 'label' => 'Zone Nord' })
        request.headers['x-spree-locale'] = 'de'
      end

      it_behaves_like 'a list without N+1 queries'

      it_behaves_like 'a list without N+1 queries' do
        before { request.headers['x-spree-locale'] = 'en' }
      end

      it 'reads labels, values and choice labels in it, falling back to the default language' do
        subject

        fields = json_response['data'].to_h { |listed| [listed['id'], listed['custom_fields'].index_by { |field| field['key'] }] }
        expect(fields[product.prefixed_id]['custom.care']).to include('label' => 'Pflege', 'value' => 'Maschinenwäsche')
        expect(fields[product2.prefixed_id]['custom.care']).to include('label' => 'Pflege', 'value' => 'Machine wash')
        expect(fields[product.prefixed_id]['custom.zone']).to include('label' => 'Zone', 'value' => 'a', 'display_value' => 'Zone Nord')
      end
    end

    it 'returns product attributes' do
      get :index

      product_data = json_response['data'].first
      expect(product_data).to include('id', 'name', 'slug')
    end

    it 'returns pagination metadata' do
      get :index, params: { page: 1, limit: 1 }

      expect(response).to have_http_status(:ok)
      expect(json_response['data'].size).to eq(1)
      expect(json_response['meta']).to include(
        'page' => 1,
        'limit' => 1,
        'count' => 2,
        'pages' => 2
      )
    end

    # The storefront may filter by tag, category and collection, never by
    # back-office values (cost price, price-list prices, channel codes): each
    # such filter answers a yes/no question about data it cannot read.
    context 'with filters on back-office data' do
      it 'ignores them' do
        get :index, params: { q: { default_variant_cost_price_lt: -1, variants_prices_amount_lt: -1, channels_code_eq: 'nope' } }

        expect(json_response['meta']['count']).to eq(2)
      end

      it 'ignores a sort through the variants' do
        get :index, params: { sort: 'variants_cost_price' }

        expect(response).to have_http_status(:ok)
        expect(json_response['meta']['count']).to eq(2)
      end

      it 'still filters by tag' do
        product.update!(tag_list: ['sale'])

        get :index, params: { q: { tags_name_cont: 'sale' } }

        expect(json_response['data'].pluck('id')).to eq([product.prefixed_id])
      end
    end

    it 'sorts Newest and Oldest in opposite orders for products published with no date' do
      product.update_columns(created_at: 2.days.ago)
      product2.update_columns(created_at: 1.day.ago)

      get :index, params: { sort: 'available_on' }
      expect(json_response['data'].pluck('id')).to eq([product.prefixed_id, product2.prefixed_id])

      get :index, params: { sort: '-available_on' }
      expect(json_response['data'].pluck('id')).to eq([product2.prefixed_id, product.prefixed_id])
    end

    it 'respects max limit limit' do
      get :index, params: { limit: 500 }

      expect(json_response['meta']['limit']).to eq(100)
    end

    # The storefront accepts the same `cf_*` sort values and `q[...]` filter
    # predicates as the Admin API — both route through the search provider.
    context 'with custom field filtering and sorting' do
      let!(:definition) do
        Spree::CustomFieldDefinition.create!(
          resource_type: 'Spree::Product',
          storefront_visible: true,
          field_type: 'Spree::CustomFields::ShortText',
          label: 'Title',
          searchable: true,
          sortable: true,
          namespace: 'custom',
          key: 'warranty'
        )
      end

      before do
        product.set_custom_field(definition, '2 Years')
        product2.set_custom_field(definition, '90 Days')
      end

      it 'filters by a cf_* predicate' do
        get :index, params: { q: { cf_custom_warranty_i_cont: '2 years' } }

        expect(response).to have_http_status(:ok)
        expect(json_response['data'].pluck('id')).to eq([product.prefixed_id])
      end

      it 'sorts by a cf_* attribute' do
        get :index, params: { sort: '-cf_custom_warranty' }

        expect(response).to have_http_status(:ok)
        expect(json_response['data'].pluck('id')).to eq([product2.prefixed_id, product.prefixed_id])
      end

      it 'ignores unknown cf_* predicates instead of erroring' do
        get :index, params: { q: { cf_bogus_field_eq: 'x' } }

        expect(response).to have_http_status(:ok)
        expect(json_response['data'].size).to eq(2)
      end
    end

    context 'with ids' do
      it 'returns the products by product id, variant id and handle, in the order asked' do
        variant = Spree::Variant.create!(sku: 'SKU-1', prices: [{ currency: 'USD', amount: 19.99 }], product: product)
        third = spree_products(:scarf).tap { |record| record.update!(status: 'active', slug: 'third-product') }

        get :index, params: { ids: ['third-product', variant.prefixed_id, product2.prefixed_id] }

        expect(response).to have_http_status(:ok)
        expect(json_response['data'].pluck('id')).to eq([third.prefixed_id, product.prefixed_id, product2.prefixed_id])
        expect(json_response['meta']).to include('count' => 3, 'page' => 1, 'pages' => 1)
      end

      it 'lists a product once, at the first id that matched it' do
        variant = Spree::Variant.create!(sku: 'SKU-2', prices: [{ currency: 'USD', amount: 19.99 }], product: product)

        get :index, params: { ids: [product2.prefixed_id, variant.prefixed_id, product.slug, product2.slug] }

        expect(json_response['data'].pluck('id')).to eq([product2.prefixed_id, product.prefixed_id])
        expect(json_response['meta']['ids']).to eq(
          product2.prefixed_id => product2.prefixed_id, variant.prefixed_id => product.prefixed_id,
          product.slug => product.prefixed_id, product2.slug => product2.prefixed_id
        )
      end

      it 'resolves an old handle' do
        product.update!(slug: 'renamed-product')
        old_slug = product.slugs.where.not(slug: 'renamed-product').pick(:slug)

        get :index, params: { ids: [old_slug] }

        expect(json_response['data'].pluck('id')).to eq([product.prefixed_id])
        expect(json_response['meta']['ids']).to eq(old_slug => product.prefixed_id)
      end

      it 'leaves out ids that match nothing the shopper may see' do
        get :index, params: {
          ids: ['no-such-product', draft_product.prefixed_id, other_store_product.prefixed_id,
                other_store_product.default_variant.prefixed_id, product.prefixed_id, '']
        }

        expect(response).to have_http_status(:ok)
        expect(json_response['data'].pluck('id')).to eq([product.prefixed_id])
      end

      it 'takes the ids comma-separated' do
        get :index, params: { ids: "#{product.prefixed_id},#{product2.prefixed_id}" }

        expect(json_response['data'].pluck('id')).to eq([product.prefixed_id, product2.prefixed_id])
      end

      it 'answers from the database, ignoring the search provider, search, filters, sort and paging' do
        expect(Spree.search_provider).not_to receive(:constantize)

        get :index, params: { ids: [product2.prefixed_id, product.prefixed_id], q: { search: 'nothing-matches' },
                              sort: 'name', page: 2, limit: 1 }

        expect(json_response['data'].pluck('id')).to eq([product2.prefixed_id, product.prefixed_id])
      end

      it 'expands associations' do
        get :index, params: { ids: [product.prefixed_id], expand: 'variants' }

        expect(json_response['data'].first).to have_key('variants')
      end

      it 'refuses more than 100 ids' do
        get :index, params: { ids: Array.new(101) { |i| "product-#{i}" } }

        expect(response).to have_http_status(:bad_request)
        expect(json_response['error']['code']).to eq('parameter_invalid')
      end

      it 'keeps a different set of ids out of the cached answer' do
        get :index, params: { ids: [product.prefixed_id] }
        etag = response.headers['ETag']

        get :index, params: { ids: [product2.prefixed_id] }

        expect(response.headers['ETag']).not_to eq(etag)
      end
    end

    context 'store scoping' do
      it 'does not return products from other stores' do
        get :index

        ids = json_response['data'].map { |p| p['id'] }
        expect(ids).not_to include(other_store_product.prefixed_id)
      end
    end

    context 'status scoping' do
      it 'does not return draft products' do
        get :index

        ids = json_response['data'].map { |p| p['id'] }
        expect(ids).not_to include(draft_product.prefixed_id)
      end
    end

    context 'currency scoping' do
      let!(:eur_only_product) do
        spree_products(:scarf).tap { |product| product.update!(status: 'active') }.tap do |p|
          p.default_variant.prices.delete_all
          p.default_variant.set_price('EUR', 20.0)
        end
      end

      before do
        allow(store).to receive(:supported_currencies_list).and_return([Money::Currency.find('USD'), Money::Currency.find('EUR')])
        stub_store_preferences(show_products_without_price: false)
      end

      it 'only returns products with prices in the current currency' do
        request.headers['x-spree-currency'] = 'USD'
        get :index

        ids = json_response['data'].map { |p| p['id'] }
        expect(ids).to include(product.prefixed_id)
        expect(ids).to include(product2.prefixed_id)
        expect(ids).not_to include(eur_only_product.prefixed_id)
      end

      it 'returns EUR products when EUR currency is requested' do
        request.headers['x-spree-currency'] = 'EUR'
        get :index

        ids = json_response['data'].map { |p| p['id'] }
        expect(ids).to include(eur_only_product.prefixed_id)
        expect(ids).not_to include(product.prefixed_id)
      end
    end

    context 'ransack filtering' do
      it 'filters products by name' do
        get :index, params: { q: { name_cont: product.name } }

        expect(response).to have_http_status(:ok)
        expect(json_response['data'].size).to eq(1)
        expect(json_response['data'].first['id']).to eq(product.prefixed_id)
      end

      # Regression for SPA pickers (`<ResourceMultiAutocomplete>` hydration):
      # the store products controller routes filters through
      # `SearchProviderSupport#search_filters`, which bypasses the base
      # `ransack_params` decoder. Without explicit decoding there, hydration
      # calls like `q[id_in][]=prod_…` return zero rows.
      context 'with q[id_in] using prefixed IDs' do
        it 'decodes prefixed IDs and returns matching rows' do
          get :index, params: { q: { id_in: [product.prefixed_id, product2.prefixed_id] } }

          expect(response).to have_http_status(:ok)
          ids = json_response['data'].map { |p| p['id'] }
          expect(ids).to contain_exactly(product.prefixed_id, product2.prefixed_id)
        end

        it 'still accepts raw integer IDs' do
          get :index, params: { q: { id_in: [product.id] } }

          expect(response).to have_http_status(:ok)
          ids = json_response['data'].map { |p| p['id'] }
          expect(ids).to eq([product.prefixed_id])
        end

        it 'decodes with q[id_eq] too' do
          get :index, params: { q: { id_eq: product2.prefixed_id } }

          expect(response).to have_http_status(:ok)
          ids = json_response['data'].map { |p| p['id'] }
          expect(ids).to eq([product2.prefixed_id])
        end
      end

      context 'filtering by option values' do
        let(:option_type) { Spree::OptionType.create!(name: 'color', label: 'Color', kind: 'color_swatch') }
        let(:option_value_red) { Spree::OptionValue.create!(option_type: option_type, name: 'red', label: 'Red') }
        let(:option_value_blue) { Spree::OptionValue.create!(option_type: option_type, name: 'blue', label: 'Blue') }
        let!(:product_with_red) do
          Spree::Product.create!(
            name: 'Product 1',
            sku: 'PRODUCT-1',
            prices: [{ currency: 'USD', amount: 19.99 }],
            status: 'active',
            channels: [store.default_channel],
            option_types: [option_type]
          ).tap do |p|
            Spree::Variant.create!(
              sku: 'SKU-3',
              product: p,
              option_values: [option_value_red],
              prices: [{ currency: 'USD', amount: 25.0 }]
            )
          end
        end
        let!(:product_with_blue) do
          Spree::Product.create!(
            name: 'Product 2',
            sku: 'PRODUCT-2',
            prices: [{ currency: 'USD', amount: 19.99 }],
            status: 'active',
            channels: [store.default_channel],
            option_types: [option_type]
          ).tap do |p|
            Spree::Variant.create!(
              sku: 'SKU-4',
              product: p,
              option_values: [option_value_blue],
              prices: [{ currency: 'USD', amount: 75.0 }]
            )
          end
        end

        it 'filters products by option value prefixed IDs' do
          get :index, params: { q: { with_option_value_ids: [option_value_red.prefixed_id] } }

          expect(response).to have_http_status(:ok)
          ids = json_response['data'].map { |p| p['id'] }
          expect(ids).to include(product_with_red.prefixed_id)
          expect(ids).not_to include(product_with_blue.prefixed_id)
        end

        it 'filters products by price range and option values combined' do
          get :index, params: { q: { with_option_value_ids: [option_value_red.prefixed_id, option_value_blue.prefixed_id], price_between: [50, 100] } }

          expect(response).to have_http_status(:ok)
          ids = json_response['data'].map { |p| p['id'] }
          expect(ids).to include(product_with_blue.prefixed_id)
          expect(ids).not_to include(product_with_red.prefixed_id)
        end

        it 'sorts by price while filtering by option values' do
          get :index, params: { sort: 'price', q: { with_option_value_ids: [option_value_red.prefixed_id, option_value_blue.prefixed_id] } }

          expect(response).to have_http_status(:ok)
          ids = json_response['data'].map { |p| p['id'] }
          expect(ids).to include(product_with_red.prefixed_id, product_with_blue.prefixed_id)
        end
      end
    end

    context 'sorting' do
      let!(:cheap_product) do
        spree_products(:scarf).tap { |product| product.update!(status: 'active', name: 'Cheap') }.tap do |p|
          p.default_variant.prices.first.update!(amount: 10.0)
        end
      end

      let!(:expensive_product) do
        spree_products(:gloves).tap { |product| product.update!(status: 'active', name: 'Expensive') }.tap do |p|
          p.default_variant.prices.first.update!(amount: 100.0)
        end
      end

      it 'sorts by price low to high' do
        get :index, params: { sort: 'price' }

        expect(response).to have_http_status(:ok)
        prices = json_response['data'].map { |p| p['price']['amount'].to_f }
        expect(prices).to eq(prices.sort)
      end

      it 'sorts by price high to low' do
        get :index, params: { sort: '-price' }

        expect(response).to have_http_status(:ok)
        prices = json_response['data'].map { |p| p['price']['amount'].to_f }
        expect(prices).to eq(prices.sort.reverse)
      end

      it 'paginates correctly when sorting by price' do
        get :index, params: { sort: 'price', page: 1, limit: 1 }

        expect(response).to have_http_status(:ok)
        expect(json_response['data'].size).to eq(1)
        expect(json_response['meta']['pages']).to be >= 2
      end

      it 'paginates correctly when sorting by price descending' do
        get :index, params: { sort: '-price', page: 1, limit: 1 }

        expect(response).to have_http_status(:ok)
        expect(json_response['data'].size).to eq(1)
        expect(json_response['meta']['pages']).to be >= 2
      end

      it 'sorts by best selling' do
        product.update!(units_sold_count: 10, revenue: 100)
        product2.update!(units_sold_count: 50, revenue: 500)

        get :index, params: { sort: 'best_selling' }

        expect(response).to have_http_status(:ok)
        ids = json_response['data'].map { |p| p['id'] }
        expect(ids.first).to eq(product2.prefixed_id)
      end

      it 'sorts by name a-z' do
        get :index, params: { sort: 'name' }

        expect(response).to have_http_status(:ok)
        names = json_response['data'].map { |p| p['name'] }
        expect(names).to eq(names.sort)
      end

      # Regression test: combining in_stock filter with price sorting caused
      # PG::UndefinedTable due to table alias conflicts on spree_variants
      it 'sorts by price while filtering in_stock' do
        get :index, params: { sort: '-price', q: { in_stock: true } }

        expect(response).to have_http_status(:ok)
      end
    end

    context 'authentication' do
      context 'without API key' do
        before { request.headers['X-Spree-Api-Key'] = nil }

        it 'returns unauthorized' do
          get :index

          expect(response).to have_http_status(:unauthorized)
          expect(json_response['error']['code']).to eq('invalid_token')
          expect(json_response['error']['message']).to be_present
        end
      end

      context 'with invalid API key' do
        before { request.headers['X-Spree-Api-Key'] = 'invalid' }

        it 'returns unauthorized' do
          get :index

          expect(response).to have_http_status(:unauthorized)
          expect(json_response['error']['code']).to eq('invalid_token')
          expect(json_response['error']['message']).to eq('Valid API key required')
        end
      end

      context 'with a secret API key' do
        before { request.headers['X-Spree-Api-Key'] = 'sk_a_secret_key_in_a_storefront' }

        it 'says the key is the wrong type, under the same error code' do
          get :index

          expect(response).to have_http_status(:unauthorized)
          expect(json_response['error']['code']).to eq('invalid_token')
          expect(json_response['error']['message']).to include('secret API key', 'publishable API key (pk_)')
        end
      end

      context 'with the API key sent as a bearer token' do
        before do
          request.headers['X-Spree-Api-Key'] = nil
          request.headers['Authorization'] = 'Bearer pk_sent_the_old_way'
        end

        it 'names the header the key belongs in' do
          get :index

          expect(response).to have_http_status(:unauthorized)
          expect(json_response['error']['message']).to include('X-Spree-Api-Key header')
        end
      end
    end
  end

  describe 'GET #show' do
    context 'with expand=line_item_fields' do
      let(:product_type) { Spree::ProductType.create!(name: 'Baseball Cap 1', store: store) }

      before do
        engraving = Spree::CustomFieldDefinition.create!(
          field_type: 'Spree::CustomFields::ShortText',
          storefront_visible: true,
          resource_type: 'Spree::LineItem',
          key: 'engraving',
          label: 'Engraving',
          storefront_writable: true,
          store: store,
          namespace: 'custom',
          validations: { max: 12 }
        )
        gift_note = Spree::CustomFieldDefinition.create!(
          storefront_visible: true,
          resource_type: 'Spree::LineItem',
          storefront_writable: true,
          field_type: 'Spree::CustomFields::LongText',
          label: 'Description',
          store: store,
          namespace: 'custom',
          key: 'gift_note'
        )
        Spree::CustomFieldDefinition.create!(
          field_type: 'Spree::CustomFields::ShortText',
          storefront_visible: true,
          resource_type: 'Spree::LineItem',
          label: 'Engraving',
          storefront_writable: true,
          store: store,
          namespace: 'custom',
          key: 'not_listed'
        )
        product_type.product_type_custom_field_definitions.create!(custom_field_definition: gift_note, sort_order: 1)
        product_type.product_type_custom_field_definitions.create!(custom_field_definition: engraving, sort_order: 0, required: true)
        product.update!(product_type: product_type)
      end

      it "lists the fields its lines take, in its type's order, required as this product requires them" do
        get :show, params: { id: product.prefixed_id, expand: 'line_item_fields' }

        expect(json_response['line_item_fields'].pluck('full_key')).to eq(%w[custom.engraving custom.gift_note])
        expect(json_response['line_item_fields'].first).
          to include('field_type' => 'short_text', 'label' => 'Engraving', 'resource_type' => 'line_item')
        expect(json_response['line_item_fields'].first['validations']).to include('required' => true, 'max' => 12)
        expect(json_response['line_item_fields'].second['validations']).to include('required' => false)
        expect(response.body).not_to include(product_type.prefixed_id)
      end

      it 'leaves them out unless asked' do
        get :show, params: { id: product.prefixed_id }

        expect(json_response).not_to have_key('line_item_fields')
      end
    end

    # An agent holds a variant's id from a lookup or a cart, and asks for
    # the product it belongs to.
    context 'finding by a variant id' do
      it 'returns the variant\'s product' do
        variant = Spree::Variant.create!(sku: 'SKU-5', prices: [{ currency: 'USD', amount: 19.99 }], product: product)

        get :show, params: { id: variant.prefixed_id }

        expect(response).to have_http_status(:ok)
        expect(json_response['id']).to eq(product.prefixed_id)
      end

      it 'still finds a product whose slug looks like a variant id' do
        product.update!(slug: 'variant_pack')

        get :show, params: { id: 'variant_pack' }

        expect(response).to have_http_status(:ok)
        expect(json_response['id']).to eq(product.prefixed_id)
      end

      it 'finds a product by its own slug even when the slug decodes to another product\'s variant' do
        variant = Spree::Variant.create!(sku: 'SKU-6', prices: [{ currency: 'USD', amount: 19.99 }], product: product2)
        product.update_column(:slug, variant.prefixed_id)

        get :show, params: { id: variant.prefixed_id }

        expect(json_response['id']).to eq(product.prefixed_id)
      end

      it 'does not reach a draft or another store\'s product through its variant' do
        [draft_product, other_store_product].each do |hidden|
          get :show, params: { id: hidden.default_variant.prefixed_id }

          expect(response).to have_http_status(:not_found)
        end
      end
    end

    context 'finding by slug' do
      it 'returns a product by slug' do
        get :show, params: { id: product.slug }

        expect(response).to have_http_status(:ok)
        expect(json_response['id']).to eq(product.prefixed_id)
        expect(json_response['name']).to eq(product.name)
        expect(json_response['slug']).to eq(product.slug)
      end

      it 'returns a product whose slug starts with the product prefix' do
        prefixed_slug = spree_products(:scarf).tap { |product| product.update!(status: 'active', slug: 'prod_launch') }

        get :show, params: { id: 'prod_launch' }

        expect(response).to have_http_status(:ok)
        expect(json_response['id']).to eq(prefixed_slug.prefixed_id)
      end
    end

    context 'after a slug rename' do
      let!(:renamed) { spree_products(:scarf).tap { |product| product.update!(status: 'active', name: 'Linen Shirt', slug: 'linen-shirt') } }

      before { renamed.update!(slug: 'linen-overshirt') }

      it 'resolves the old slug and returns the current one' do
        get :show, params: { id: 'linen-shirt' }

        expect(response).to have_http_status(:ok)
        expect(json_response['id']).to eq(renamed.prefixed_id)
        expect(json_response['slug']).to eq('linen-overshirt')
      end

      it 'returns not found for an old slug of a draft product' do
        renamed.update!(status: 'draft')

        get :show, params: { id: 'linen-shirt' }

        expect(response).to have_http_status(:not_found)
      end

      it "returns not found for an old slug of another store's product" do
        # The first rename puts a slug in the history, which a fixture has none of.
        other_store_product.update!(slug: 'other-store-original')
        other_store_product.update!(slug: 'other-store-renamed')
        old_slug = other_store_product.slugs.where.not(slug: 'other-store-renamed').pick(:slug)

        get :show, params: { id: old_slug }

        expect(response).to have_http_status(:not_found)
      end

      it 'returns not found for an old slug of a product outside the buyer catalog' do
        user = spree_customers(:jane)
        company = Spree::Company.create!(name: 'Acme Corp 2', store: store)
        catalog = Spree::Catalog.create!(name: 'Wholesale Catalog 2', active: true, store: store)
        Spree::CatalogAssignment.create!(catalog: catalog, assignable: company)
        catalog.add_products([product.id])
        Spree::CompanyMembership.create!(company: company, customer: user)
        request.headers['Authorization'] = "Bearer #{Spree::Api::V3::TestingSupport.generate_jwt(user)}"

        get :show, params: { id: 'linen-shirt' }

        expect(response).to have_http_status(:not_found)
      end
    end

    context 'finding by prefix_id' do
      it 'returns a product by prefix_id' do
        get :show, params: { id: product.prefixed_id }

        expect(response).to have_http_status(:ok)
        expect(json_response['id']).to eq(product.prefixed_id)
        expect(json_response['name']).to eq(product.name)
        expect(json_response['slug']).to eq(product.slug)
      end
    end

    context 'with translations', if: Spree::Product.include?(Spree::TranslatableResource) do
      let!(:translated_product) do
        spree_products(:scarf).tap { |record| record.update!(status: 'active', name: 'English Product', slug: 'english-product') }.tap do |p|
          Mobility.with_locale(:fr) do
            p.name = 'Produit Français'
            p.slug = 'produit-francais'
            p.save!
          end
        end
      end

      before do
        allow(store).to receive(:supported_locales_list).and_return(%w[en fr])
        allow(store).to receive(:default_locale).and_return('en')
      end

      it 'finds product by English slug with English locale' do
        request.headers['x-spree-locale'] = 'en'
        get :show, params: { id: 'english-product' }

        expect(response).to have_http_status(:ok)
        expect(json_response['name']).to eq('English Product')
        expect(json_response['slug']).to eq('english-product')
      end

      it 'finds product by French slug with French locale' do
        request.headers['x-spree-locale'] = 'fr'
        get :show, params: { id: 'produit-francais' }

        expect(response).to have_http_status(:ok)
        expect(json_response['name']).to eq('Produit Français')
        expect(json_response['slug']).to eq('produit-francais')
      end

      it 'returns translated content based on locale header' do
        request.headers['x-spree-locale'] = 'fr'
        get :show, params: { id: translated_product.prefixed_id }

        expect(response).to have_http_status(:ok)
        expect(json_response['name']).to eq('Produit Français')
      end

      it 'returns 404 when searching French slug with English locale' do
        request.headers['x-spree-locale'] = 'en'
        get :show, params: { id: 'produit-francais' }

        expect(response).to have_http_status(:not_found)
      end

      it 'resolves an old translated slug and returns the current one' do
        Mobility.with_locale(:fr) { translated_product.update!(slug: 'produit-en-francais') }
        request.headers['x-spree-locale'] = 'fr'

        get :show, params: { id: 'produit-francais' }

        expect(response).to have_http_status(:ok)
        expect(json_response['id']).to eq(translated_product.prefixed_id)
        expect(json_response['slug']).to eq('produit-en-francais')
      end

      context 'locale fallback' do
        let!(:english_only_product) do
          spree_products(:gloves).tap { |product| product.update!(status: 'active', name: 'English Only', slug: 'english-only') }
        end

        it 'falls back to default locale when product has no translation in requested locale' do
          request.headers['x-spree-locale'] = 'fr'
          get :show, params: { id: 'english-only' }

          expect(response).to have_http_status(:ok)
          expect(json_response['id']).to eq(english_only_product.prefixed_id)
          # Name returns English since no French translation exists
          expect(json_response['name']).to eq('English Only')
        end

        it 'resolves an old default-locale slug when the product has no translation in the requested locale' do
          english_only_product.update!(slug: 'english-only-renamed')
          request.headers['x-spree-locale'] = 'fr'

          get :show, params: { id: 'english-only' }

          expect(response).to have_http_status(:ok)
          expect(json_response['id']).to eq(english_only_product.prefixed_id)
          expect(json_response['slug']).to eq('english-only-renamed')
        end

        it 'returns translated content when translation exists' do
          request.headers['x-spree-locale'] = 'fr'
          get :show, params: { id: 'english-product' }

          expect(response).to have_http_status(:ok)
          expect(json_response['id']).to eq(translated_product.prefixed_id)
          expect(json_response['name']).to eq('Produit Français')
        end
      end
    end

    context 'error handling' do
      it 'returns not found for non-existent product' do
        get :show, params: { id: 'non-existent-slug' }

        expect(response).to have_http_status(:not_found)
        expect(json_response['error']['code']).to eq('record_not_found')
        expect(json_response['error']['message']).to be_present
      end

      it 'returns not found for product from another store' do
        get :show, params: { id: other_store_product.slug }

        expect(response).to have_http_status(:not_found)
        expect(json_response['error']['code']).to eq('record_not_found')
      end

      it 'returns not found for draft product' do
        get :show, params: { id: draft_product.slug }

        expect(response).to have_http_status(:not_found)
        expect(json_response['error']['code']).to eq('record_not_found')
      end
    end
  end

  describe 'locale and currency headers' do
    context 'x-spree-locale header' do
      before do
        allow(store).to receive(:supported_locales_list).and_return(%w[en fr])
        allow(store).to receive(:default_locale).and_return('en')
      end

      it 'sets locale from header' do
        request.headers['x-spree-locale'] = 'fr'
        get :index

        expect(response).to have_http_status(:ok)
        expect(I18n.locale).to eq(:fr)
      end

      it 'falls back to default locale for unsupported locale' do
        request.headers['x-spree-locale'] = 'de'
        get :index

        expect(response).to have_http_status(:ok)
        expect(I18n.locale).to eq(:en)
      end
    end

    context 'x-spree-currency header' do
      before do
        allow(store).to receive(:supported_currencies_list).and_return([Money::Currency.find('USD'), Money::Currency.find('EUR')])
        allow(store).to receive(:default_currency).and_return('USD')
      end

      it 'sets currency from header' do
        request.headers['x-spree-currency'] = 'EUR'
        get :index

        expect(response).to have_http_status(:ok)
        expect(controller.send(:current_currency)).to eq('EUR')
      end

      it 'falls back to default currency for unsupported currency' do
        request.headers['x-spree-currency'] = 'GBP'
        get :index

        expect(response).to have_http_status(:ok)
        expect(controller.send(:current_currency)).to eq('USD')
      end
    end
  end
end
