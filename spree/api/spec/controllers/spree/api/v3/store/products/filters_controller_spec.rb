require 'spec_helper'

RSpec.describe Spree::Api::V3::Store::Products::FiltersController, type: :controller do
  use_record_fixtures

  render_views

  include_context 'API v3 Store'

  let!(:category) { Spree::Category.create!(name: 'Category 1', channels: [store.default_channel]) }
  let!(:child_taxon1) { Spree::Category.create!(parent: category, name: 'Shirts', channels: [store.default_channel]) }
  let!(:child_taxon2) { Spree::Category.create!(parent: category, name: 'Pants', channels: [store.default_channel]) }

  let(:option_type_size) { Spree::OptionType.create!(name: 'size', label: 'Size', filterable: true, position: 1) }
  let(:option_type_color) { Spree::OptionType.create!(name: 'color', label: 'Color', filterable: true, position: 2) }
  let(:option_value_small) { Spree::OptionValue.create!(option_type: option_type_size, name: 'small', label: 'S', position: 1) }
  let(:option_value_medium) { Spree::OptionValue.create!(option_type: option_type_size, name: 'medium', label: 'M', position: 2) }
  let(:option_value_red) { Spree::OptionValue.create!(option_type: option_type_color, name: 'red', label: 'Red', position: 1) }
  let(:option_value_blue) { Spree::OptionValue.create!(option_type: option_type_color, name: 'blue', label: 'Blue', position: 2) }

  let!(:product1) do
    spree_products(:shirt).tap { |product| product.update!(status: 'active', categories: [child_taxon1]) }.tap do |p|
      p.option_types << option_type_size
      p.option_types << option_type_color
      Spree::Variant.create!(
        sku: 'SKU-1',
        prices: [{ currency: 'USD', amount: 19.99 }],
        product: p,
        option_values: [option_value_small, option_value_red]
      )
    end
  end

  let!(:product2) do
    spree_products(:cap).tap { |product| product.update!(status: 'active', categories: [child_taxon1]) }.tap do |p|
      p.option_types << option_type_size
      Spree::Variant.create!(
        sku: 'SKU-2',
        prices: [{ currency: 'USD', amount: 19.99 }],
        product: p,
        option_values: [option_value_medium]
      )
    end
  end

  let!(:product3) do
    spree_products(:belt).tap { |product| product.update!(status: 'active', categories: [child_taxon2]) }.tap do |p|
      p.option_types << option_type_color
      Spree::Variant.create!(
        sku: 'SKU-3',
        prices: [{ currency: 'USD', amount: 19.99 }],
        product: p,
        option_values: [option_value_blue]
      )
    end
  end

  before do
    request.headers['X-Spree-Api-Key'] = api_key.token
    # Leaves three products to list.
    Spree::Product.where.not(id: [product1, product2, product3]).update_all(status: 'draft')
  end

  describe 'GET #index' do
    it 'returns filter metadata' do
      get :index

      expect(response).to have_http_status(:ok)
      expect(json_response).to have_key('filters')
      expect(json_response).to have_key('sort_options')
      expect(json_response).to have_key('default_sort')
      expect(json_response).to have_key('total_count')
    end

    it 'returns price filter' do
      get :index

      price_filter = json_response['filters'].find { |f| f['type'] == 'price_range' }
      expect(price_filter).to be_present
      expect(price_filter['id']).to eq('price')
      expect(price_filter).to have_key('min')
      expect(price_filter).to have_key('max')
      expect(price_filter).to have_key('currency')
    end

    context 'on a channel that hides prices from guests' do
      before do
        store.default_channel.update!(preferred_storefront_access: 'prices_hidden')
        request.headers['X-Spree-Channel'] = store.default_channel.code
      end

      it 'leaves out the price range for a guest' do
        get :index

        expect(response).to have_http_status(:ok)
        expect(json_response['filters'].pluck('type')).not_to include('price_range')
      end

      it 'shows the price range to a signed-in customer' do
        request.headers['Authorization'] = "Bearer #{jwt_token}"

        get :index

        expect(json_response['filters'].pluck('type')).to include('price_range')
      end
    end

    it 'returns availability filter' do
      get :index

      availability_filter = json_response['filters'].find { |f| f['type'] == 'availability' }
      expect(availability_filter).to be_present
      expect(availability_filter['options']).to include(
        hash_including('id' => 'in_stock'),
        hash_including('id' => 'out_of_stock')
      )
    end

    it 'returns option type filters with counts' do
      get :index

      size_filter = json_response['filters'].find { |f| f['name'] == 'size' }
      expect(size_filter).to be_present
      expect(size_filter['type']).to eq('option')
      expect(size_filter['label']).to eq('Size')

      size_options = size_filter['options']
      expect(size_options.map { |o| o['label'] }).to include('S', 'M')

      small_option = size_options.find { |o| o['label'] == 'S' }
      expect(small_option['count']).to eq(1)
    end

    # Every product here is listed, since each has something to sell, but a
    # value carried only by a variant the shopper cannot buy is not on offer.
    context 'with variants a shopper cannot buy' do
      let!(:product3_red) do
        Spree::Variant.create!(
          sku: 'SKU-4',
          prices: [{ currency: 'USD', amount: 19.99 }],
          product: product3,
          option_values: [option_value_red]
        )
      end
      let(:product3_blue) { product3.variants.detect { |variant| variant.option_values.include?(option_value_blue) } }

      before do
        Spree::StockLevel.update_all(count_on_hand: 5, backorderable: false)
        Spree::StockLevel.where(variant: product3_blue).update_all(count_on_hand: 0)
        product2.variants.detect { |variant| variant.option_values.include?(option_value_medium) }.prices.delete_all
      end

      def option_counts(filters, name)
        filters.find { |f| f['name'] == name }['options'].to_h { |o| [o['label'], o['count']] }
      end

      it 'counts an out-of-stock value but not an unpriced one' do
        get :index

        expect(option_counts(json_response['filters'], 'size')).to eq('S' => 1)
        expect(option_counts(json_response['filters'], 'color')).to eq('Red' => 2, 'Blue' => 1)
      end

      it 'leaves out an out-of-stock value when the shopper asks for stock' do
        get :index, params: { q: { in_stock: true } }

        expect(option_counts(json_response['filters'], 'color')).to eq('Red' => 2)
      end

      context 'with a real cache' do
        around do |example|
          original_cache = Rails.cache
          Rails.cache = ActiveSupport::Cache::MemoryStore.new
          example.run
        ensure
          Rails.cache = original_cache
        end

        it 'counts the unpriced value once the store starts showing products without a price' do
          get :index
          expect(option_counts(json_response['filters'], 'size')).to eq('S' => 1)

          stub_store_preferences(show_products_without_price: true)

          get :index
          expect(option_counts(json_response['filters'], 'size')).to eq('S' => 1, 'M' => 1)
        end
      end
    end

    # Facets describe the listing the buyer gets, so a buyer narrowed to a
    # catalog must not learn about products outside it.
    context 'for a buyer narrowed to a company catalog' do
      let(:company) { Spree::Company.create!(name: 'Acme Corp 1', store: store) }
      let(:catalog) { Spree::Catalog.create!(name: 'Wholesale Catalog 1', active: true, store: store) }

      before do
        Spree::CatalogAssignment.create!(catalog: catalog, assignable: company)
        catalog.add_products([product2.id])
        Spree::CompanyMembership.create!(company: company, customer: user)
        request.headers['Authorization'] = "Bearer #{jwt_token}"
      end

      it 'describes only the products in the catalog' do
        get :index

        expect(response).to have_http_status(:ok)
        expect(json_response['total_count']).to eq(1)
        expect(json_response['filters'].find { |f| f['name'] == 'color' }).to be_nil
      end
    end

    # Two channels or two markets can list different products whose count and
    # timestamps happen to match, so neither may be served the other's facets.
    context 'with a shared cache', :caching do
      before { allow(Rails).to receive(:cache).and_return(ActiveSupport::Cache::MemoryStore.new) }

      def color_labels
        json_response['filters'].find { |f| f['name'] == 'color' }.to_h.fetch('options', []).pluck('label')
      end

      it 'does not serve one channel the facets cached for another' do
        other_channel = Spree::Channel.create!(name: 'Channel 1', store: store, code: 'wholesale')
        other_channel.publish_records(Spree::Category, Spree::Category.ids, publish_events: false)
        other_channel.add_products([product2.id, product3.id])
        store.default_channel.remove_products([product3.id])
        Spree::Product.update_all(updated_at: 1.hour.ago)

        get :index
        expect(color_labels).to eq(['Red'])

        request.headers['X-Spree-Channel'] = other_channel.code
        get :index
        expect(color_labels).to eq(['Blue'])
      end

      it 'does not serve one market the facets cached for another' do
        market_a = Spree::Market.create!(
          countries: [Spree::Country.by_iso('FR')],
          name: 'Market 1',
          default_locale: 'en',
          store: store,
          currency: 'USD'
        )
        market_b = Spree::Market.create!(
          countries: [Spree::Country.by_iso('DE')],
          name: 'Market 2',
          default_locale: 'en',
          store: store,
          currency: 'USD'
        )
        product1.update!(market_availability: 'only', market_ids: [market_a.prefixed_id])
        product3.update!(market_availability: 'only', market_ids: [market_b.prefixed_id])
        Spree::Product.update_all(updated_at: 1.hour.ago)

        request.headers['X-Spree-Country'] = market_a.countries.first.iso
        get :index
        expect(color_labels).to eq(['Red'])

        request.headers['X-Spree-Country'] = market_b.countries.first.iso
        get :index
        expect(color_labels).to eq(['Blue'])
      end

      it 'refreshes after a product changes within the same second' do
        seller = Spree::Seller.create!(name: 'Seller 1', store: store, status: 'approved')
        product1.update!(seller: seller)
        written_at = Time.current.change(usec: 0)
        Spree::Product.update_all(updated_at: written_at)

        get :index, params: { q: { seller_id_eq: seller.prefixed_id } }
        expect(json_response['total_count']).to eq(1)

        Spree::Product.where(id: product1.id).update_all(seller_id: nil, updated_at: written_at + 0.5)
        get :index, params: { q: { seller_id_eq: seller.prefixed_id } }
        expect(json_response['total_count']).to eq(0)
      end
    end

    it 'returns all sort options' do
      get :index

      sort_ids = json_response['sort_options'].map { |s| s['id'] }
      expect(sort_ids).to include(
        'manual', 'best_selling', 'price', '-price',
        '-available_on', 'available_on', 'name', '-name'
      )
    end

    it 'invalidates cached sort options when a custom_field definition becomes sortable' do
      get :index
      expect(json_response['sort_options'].map { |s| s['id'] }).not_to include('cf_custom_weight')

      Spree::CustomFieldDefinition.create!(
        resource_type: 'Spree::Product',
        storefront_visible: true,
        field_type: 'Spree::CustomFields::Number',
        sortable: true,
        namespace: 'custom',
        key: 'weight',
        label: 'Weight'
      )

      get :index
      expect(json_response['sort_options'].map { |s| s['id'] }).to include(
        'cf_custom_weight', '-cf_custom_weight'
      )
    end

    it 'returns total product count' do
      get :index

      expect(json_response['total_count']).to eq(3)
    end

    context 'with category_id parameter' do
      it 'scopes filters to category' do
        get :index, params: { category_id: child_taxon1.prefixed_id }

        expect(json_response['total_count']).to eq(2) # Only products in child_taxon1
      end

      it 'returns child categories as filter options' do
        get :index, params: { category_id: category.prefixed_id }

        category_filter = json_response['filters'].find { |f| f['type'] == 'category' }
        expect(category_filter).to be_present

        category_options = category_filter['options']
        expect(category_options.map { |t| t['name'] }).to include('Shirts', 'Pants')
      end

      it 'defaults a category to manual sort (category does not drive default_sort in 6.0)' do
        category.update!(sort_order: 'price asc', channels: [store.default_channel])

        get :index, params: { category_id: category.prefixed_id }

        expect(json_response['default_sort']).to eq('manual')
      end

      it 'counts nothing for an unpublished category rather than the whole store' do
        child_taxon1.publications.delete_all

        get :index, params: { category_id: child_taxon1.prefixed_id }

        expect(json_response['total_count']).to eq(0)
      end

      it 'offers only the child categories this channel shows', :caching do
        allow(Rails).to receive(:cache).and_return(ActiveSupport::Cache::MemoryStore.new)
        get :index, params: { category_id: category.prefixed_id }
        child_taxon1.publications.delete_all

        get :index, params: { category_id: category.prefixed_id }

        category_filter = json_response['filters'].find { |f| f['type'] == 'category' }
        expect(category_filter.to_h.fetch('options', []).pluck('name')).not_to include('Shirts')
      end
    end

    context 'with collection_id parameter' do
      let!(:collection) { Spree::Collection.create!(name: 'Collection 1', store: store, sort_order: 'price asc', channels: [store.default_channel]) }

      before { Spree::ProductCollection.create!(collection: collection, product: product1, source: 'manual') }

      it 'scopes filters to the collection' do
        get :index, params: { collection_id: collection.prefixed_id }

        expect(json_response['total_count']).to eq(1)
      end

      it 'returns default_sort from the collection' do
        get :index, params: { collection_id: collection.prefixed_id }

        expect(json_response['default_sort']).to eq('price')
      end

      it 'counts nothing for an unpublished collection rather than the whole store' do
        collection.publications.delete_all

        get :index, params: { collection_id: collection.prefixed_id }

        expect(json_response['total_count']).to eq(0)
      end

      it 'does not share cached facets with the unfiltered request', :caching do
        collection.publications.delete_all
        allow(Rails).to receive(:cache).and_return(ActiveSupport::Cache::MemoryStore.new)

        get :index
        get :index, params: { collection_id: collection.prefixed_id }

        expect(json_response['total_count']).to eq(0)
      end
    end

    context 'with ransack query params' do
      it 'applies ransack filters to scope' do
        get :index, params: { q: { name_cont: product1.name } }

        expect(json_response['total_count']).to eq(1)
      end

      it "counts only a seller's products on their page" do
        seller = Spree::Seller.create!(name: 'Seller 2', store: store, status: 'approved')
        product2.update!(seller: seller)

        get :index, params: { q: { seller_id_eq: seller.prefixed_id } }

        expect(json_response['total_count']).to eq(1)
      end

      it 'ignores a q that is not a hash' do
        get :index, params: { q: '[object Object]' }

        expect(response).to have_http_status(:ok)
        expect(json_response['total_count']).to eq(3)
      end
    end

    context 'without API key' do
      before { request.headers['X-Spree-Api-Key'] = nil }

      it 'returns unauthorized' do
        get :index

        expect(response).to have_http_status(:unauthorized)
      end
    end
  end
end
