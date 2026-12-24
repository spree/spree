require 'spec_helper'

RSpec.describe Spree::Api::V3::Admin::ProductsController, type: :controller do
  use_record_fixtures

  render_views

  include_context 'API v3 Admin authenticated'

  let!(:product) { spree_products(:shirt) }

  describe 'seller' do
    let!(:seller) { Spree::Seller.create!(store: store, name: 'Sparks Audio') }
    let!(:seller_product) { spree_products(:cap).tap { |product| product.update!(seller: seller, name: 'Seller Item') } }
    let!(:own_product) { spree_products(:belt).tap { |product| product.update!(name: 'First Party Item') } }

    before { request.headers.merge!(headers) }

    # The name rides along so a products list can show who sells a row without
    # a request per seller.
    it 'serializes the seller, and nothing for a first-party product' do
      get :index, params: { q: { id_in: [seller_product.prefixed_id, own_product.prefixed_id] } }, as: :json

      rows = json_response['data'].index_by { |row| row['name'] }
      expect(rows['Seller Item']['seller_id']).to eq(seller.prefixed_id)
      expect(rows['Seller Item']['seller_name']).to eq('Sparks Audio')
      expect(rows['First Party Item']['seller_id']).to be_nil
      expect(rows['First Party Item']['seller_name']).to be_nil
    end

    it 'filters to one seller' do
      get :index, params: { q: { seller_id_eq: seller.id } }, as: :json

      expect(json_response['data'].pluck('name')).to eq(['Seller Item'])
    end

    # "Sold by us" is a question a marketplace operator asks constantly.
    it 'filters to the products nobody sells but the marketplace' do
      get :index, params: { q: { seller_id_null: true }, limit: 100 }, as: :json

      expect(json_response['data'].pluck('name')).to include('First Party Item')
      expect(json_response['data'].pluck('name')).not_to include('Seller Item')
    end
  end

  describe 'stock total' do
    let(:location) { spree_stock_locations(:warehouse) }

    # Clears the list for the products whose stock is summed.
    before { store.products.delete_all }

    before { request.headers.merge!(headers) }

    def stocked_product(name, *counts)
      Spree::Product.create!(
        sku: "PRODUCT-#{SecureRandom.hex(3)}",
        status: 'active',
        prices: [{ currency: 'USD', amount: 19.99 }],
        store: store,
        name: name
      ).tap do |stocked|
        Spree::Variant.create!(
          sku: "SKU-#{SecureRandom.hex(3)}",
          prices: [{ currency: 'USD', amount: 19.99 }],
          product: stocked
        ) while stocked.reload.variants.size < counts.size
        stocked.variants.each { |variant| variant.stock_levels.update_all(count_on_hand: 0) }
        stocked.variants.zip(counts).each do |variant, count|
          location.stock_level_or_create(variant).update!(count_on_hand: count)
        end
      end
    end

    def row_for(name)
      json_response['data'].find { |row| row['name'] == name }
    end

    it 'sums what every variant has on hand' do
      stocked_product('Two Variants', 3, 4)

      get :index, as: :json

      expect(row_for('Two Variants')['total_on_hand']).to eq(7)
    end

    # Untracked stock is unlimited, which is not a number to send.
    it 'is null when a variant does not track inventory' do
      untracked = stocked_product('Untracked', 3, 4)
      untracked.variants.last.update!(track_inventory: false)

      get :index, as: :json

      expect(row_for('Untracked')['total_on_hand']).to be_nil
    end

    it_behaves_like 'a list without N+1 queries' do
      subject { get :index, as: :json }

      let!(:records) { %w[First Second Third].map { |name| stocked_product(name, 1, 2) } }
    end
  end

  describe 'GET #index' do
    subject { get :index, params: {}, as: :json }

    before { request.headers.merge!(headers) }

    it 'returns products list' do
      store.products.where.not(id: product).delete_all
      subject

      expect(response).to have_http_status(:ok)
      expect(json_response['data']).to be_an(Array)
      expect(json_response['data'].length).to eq(1)
      expect(json_response['data'].first['id']).to eq(product.prefixed_id)
      expect(json_response['data'].first['name']).to eq(product.name)
    end

    it 'includes admin-only fields' do
      subject

      data = json_response['data'].first
      expect(data).to have_key('status')
    end

    it 'returns pagination metadata' do
      subject

      expect(json_response['meta']).to include('page', 'limit', 'count', 'pages')
    end

    context 'with custom field filtering and sorting' do
      let!(:material) do
        Spree::CustomFieldDefinition.create!(
          resource_type: 'Spree::Product',
          storefront_visible: true,
          field_type: 'Spree::CustomFields::ShortText',
          label: 'Title',
          searchable: true,
          namespace: 'custom',
          key: 'material'
        )
      end
      let!(:weight) do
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
      let!(:other_product) { spree_products(:cap).tap { |product| product.update!(name: 'Unique Widget') } }

      before do
        store.products.where.not(id: [product, other_product]).delete_all
        product.set_custom_field(material, 'wool')
        product.set_custom_field(weight, '10')
        other_product.set_custom_field(material, 'cotton')
        other_product.set_custom_field(weight, '2')
      end

      it 'filters by a cf_* text predicate' do
        get :index, params: { q: { cf_custom_material_cont: 'wool' } }, as: :json

        expect(response).to have_http_status(:ok)
        expect(json_response['data'].map { |p| p['id'] }).to eq([product.prefixed_id])
      end

      it 'filters case-insensitively with the cf_* i_cont predicate' do
        get :index, params: { q: { cf_custom_material_i_cont: 'WOOL' } }, as: :json

        expect(response).to have_http_status(:ok)
        expect(json_response['data'].map { |p| p['id'] }).to eq([product.prefixed_id])
      end

      it 'filters by a cf_* numeric predicate' do
        get :index, params: { q: { cf_custom_weight_lt: '5' } }, as: :json

        expect(response).to have_http_status(:ok)
        expect(json_response['data'].map { |p| p['id'] }).to eq([other_product.prefixed_id])
      end

      it 'sorts by a cf_* attribute' do
        get :index, params: { sort: '-cf_custom_weight' }, as: :json

        expect(response).to have_http_status(:ok)
        expect(json_response['data'].map { |p| p['id'] }).to eq([product.prefixed_id, other_product.prefixed_id])
      end

      it 'ignores unknown cf_* predicates instead of erroring' do
        get :index, params: { q: { cf_bogus_field_eq: 'x' } }, as: :json

        expect(response).to have_http_status(:ok)
        expect(json_response['data'].length).to eq(2)
      end

      it 'exposes custom field values when expanded' do
        get :index, params: { expand: 'custom_fields' }, as: :json

        expect(response).to have_http_status(:ok)
        data = json_response['data'].find { |p| p['id'] == product.prefixed_id }
        values = data['custom_fields'].map { |f| f['value'].to_s }
        expect(values).to include('wool')
      end
    end

    context 'with ransack filtering' do
      let!(:other_product) { spree_products(:cap).tap { |product| product.update!(name: 'Unique Widget') } }

      it 'filters by name' do
        get :index, params: { q: { name_cont: 'Unique' } }, as: :json

        expect(response).to have_http_status(:ok)
        expect(json_response['data'].length).to eq(1)
        expect(json_response['data'].first['id']).to eq(other_product.prefixed_id)
      end

      # The dashboard's "contains" filter operator emits `i_cont`.
      it 'filters by name case-insensitively with i_cont' do
        get :index, params: { q: { name_i_cont: 'unique WIDGET' } }, as: :json

        expect(response).to have_http_status(:ok)
        expect(json_response['data'].map { |p| p['id'] }).to eq([other_product.prefixed_id])
      end

      it 'filters to gift card products' do
        gift_card_product = spree_products(:scarf).tap { |product| product.update_columns(gift_card: true) }

        get :index, params: { q: { gift_card_eq: true } }, as: :json

        expect(response).to have_http_status(:ok)
        expect(json_response['data'].pluck('id')).to eq([gift_card_product.prefixed_id])
      end

      context 'filtering by channel via channels_id_in' do
        let(:pos_channel) { Spree::Channel.create!(store: store, code: 'pos', name: 'POS') }
        let!(:pos_product) { spree_products(:belt) }
        let!(:default_channel_product) { spree_products(:scarf) }

        before do
          # Override the auto-publish on the default channel so each product is
          # on exactly one channel — clean assertion target.
          pos_product.product_publications.destroy_all
          default_channel_product.product_publications.destroy_all
          pos_channel.add_products([pos_product.id])
          store.default_channel.add_products([default_channel_product.id])
        end

        it 'returns only products published on the requested channel' do
          get :index, params: { q: { channels_id_in: [pos_channel.id] }, limit: 100 }, as: :json

          expect(response).to have_http_status(:ok)
          ids = json_response['data'].map { |p| p['id'] }
          expect(ids).to include(pos_product.prefixed_id)
          expect(ids).not_to include(default_channel_product.prefixed_id)
        end
      end
    end

    # Regression for SPA pickers (`<ResourceMultiAutocomplete>` hydration):
    # the products controller bypasses `ransack_params` for its custom
    # search-provider flow, so prefixed-ID decoding has to live inside
    # `#collection`. Without it `q[id_in][]=prod_…` returns zero rows.
    context 'with q[id_in] using prefixed IDs' do
      let!(:other_product) { spree_products(:cap) }
      let!(:third_product) { spree_products(:belt) }

      it 'decodes prefixed IDs and returns matching rows' do
        get :index,
            params: { q: { id_in: [product.prefixed_id, third_product.prefixed_id] } },
            as: :json

        expect(response).to have_http_status(:ok)
        ids = json_response['data'].map { |p| p['id'] }
        expect(ids).to contain_exactly(product.prefixed_id, third_product.prefixed_id)
      end

      it 'still accepts raw integer IDs' do
        get :index, params: { q: { id_in: [product.id] } }, as: :json

        expect(response).to have_http_status(:ok)
        ids = json_response['data'].map { |p| p['id'] }
        expect(ids).to eq([product.prefixed_id])
      end

      it 'decodes with q[id_eq] too' do
        get :index, params: { q: { id_eq: other_product.prefixed_id } }, as: :json

        expect(response).to have_http_status(:ok)
        ids = json_response['data'].map { |p| p['id'] }
        expect(ids).to eq([other_product.prefixed_id])
      end

      it 'decodes prefixed IDs for q[id_not_in]' do
        get :index,
            params: { q: { id_not_in: [product.prefixed_id, third_product.prefixed_id] }, limit: 100 },
            as: :json

        expect(response).to have_http_status(:ok)
        ids = json_response['data'].map { |p| p['id'] }
        expect(ids).not_to include(product.prefixed_id, third_product.prefixed_id)
        expect(ids).to include(other_product.prefixed_id)
      end
    end

    context 'with q[search] (full-text search)' do
      let!(:matching_product) { spree_products(:cap).tap { |product| product.update!(name: 'Espresso Machine') } }
      let!(:non_matching_product) { spree_products(:belt).tap { |product| product.update!(name: 'Garden Hose') } }

      it 'matches by product name' do
        get :index, params: { q: { search: 'Espresso' } }, as: :json

        expect(response).to have_http_status(:ok)
        ids = json_response['data'].map { |p| p['id'] }
        expect(ids).to include(matching_product.prefixed_id)
        expect(ids).not_to include(non_matching_product.prefixed_id)
      end

      it 'matches by default variant SKU' do
        matching_product.default_variant.update!(sku: 'ESPRESSO-PRO-2026')

        get :index, params: { q: { search: 'ESPRESSO-PRO' } }, as: :json

        expect(response).to have_http_status(:ok)
        ids = json_response['data'].map { |p| p['id'] }
        expect(ids).to include(matching_product.prefixed_id)
        expect(ids).not_to include(non_matching_product.prefixed_id)
      end

      it 'returns no results when nothing matches' do
        get :index, params: { q: { search: 'xqzwkj-no-such-product' } }, as: :json

        expect(response).to have_http_status(:ok)
        expect(json_response['data']).to be_empty
      end
    end

    context 'with sorting' do
      let!(:second_product) { spree_products(:cap).tap { |product| product.update!(name: 'Alpha Product') } }

      it 'sorts by name ascending' do
        get :index, params: { sort: 'name' }, as: :json

        names = json_response['data'].map { |p| p['name'] }
        expect(names).to eq(names.sort)
      end

      it 'sorts by name descending' do
        get :index, params: { sort: '-name' }, as: :json

        names = json_response['data'].map { |p| p['name'] }
        expect(names).to eq(names.sort.reverse)
      end

      context 'by name in a non-default locale' do
        let!(:translated_product) { spree_products(:belt).tap { |product| product.update!(name: 'Zulu Product') } }

        before do
          Spree::Product::Translation.create!(translated_model: translated_product, locale: 'de', name: 'Aal')
          allow(controller).to receive(:current_locale).and_return('de')
        end

        it 'sorts filtered products by the translation, falling back to the base name' do
          ids = [product, second_product, translated_product].map(&:prefixed_id)
          get :index, params: { sort: 'name', q: { id_in: ids } }, as: :json

          expect(response).to have_http_status(:ok)
          expect(json_response['data'].pluck('id')).to eq([translated_product, second_product, product].map(&:prefixed_id))
        end
      end

      context 'by price' do
        let!(:cheap_product) do
          spree_products(:belt).tap { |product| product.update!(name: 'Cheap') }.tap do |p|
            p.default_variant.prices.first.update!(amount: 10.0)
          end
        end

        let!(:expensive_product) do
          spree_products(:scarf).tap { |product| product.update!(name: 'Expensive') }.tap do |p|
            p.default_variant.prices.first.update!(amount: 100.0)
          end
        end

        before { Spree::Product.where.not(id: [product.id, cheap_product.id, expensive_product.id]).delete_all }

        it 'sorts by price ascending' do
          get :index, params: { sort: 'price' }, as: :json

          expect(response).to have_http_status(:ok)
          prices = json_response['data'].map { |p| p['price']['amount'].to_f }
          expect(prices).to eq(prices.sort)
        end

        it 'sorts by price descending' do
          get :index, params: { sort: '-price' }, as: :json

          expect(response).to have_http_status(:ok)
          prices = json_response['data'].map { |p| p['price']['amount'].to_f }
          expect(prices).to eq(prices.sort.reverse)
        end

        it 'paginates correctly when sorting by price' do
          get :index, params: { sort: 'price', page: 1, limit: 1 }, as: :json

          expect(response).to have_http_status(:ok)
          expect(json_response['data'].size).to eq(1)
          expect(json_response['meta']['pages']).to be >= 2
        end
      end
    end

    context 'without authentication' do
      let(:headers) { {} }

      it 'returns 401 unauthorized' do
        subject
        expect(response).to have_http_status(:unauthorized)
      end
    end
  end

  describe 'GET #show' do
    subject { get :show, params: { id: product.prefixed_id }, as: :json }

    before { request.headers.merge!(headers) }

    it 'returns the product' do
      subject

      expect(response).to have_http_status(:ok)
      expect(json_response['id']).to eq(product.prefixed_id)
      expect(json_response['name']).to eq(product.name)
      expect(json_response['slug']).to eq(product.slug)
    end

    it 'includes admin-only fields' do
      subject

      expect(json_response).to have_key('status')
    end

    context 'with expand' do
      it 'expands variants' do
        get :show, params: { id: product.prefixed_id, expand: 'variants' }, as: :json

        expect(response).to have_http_status(:ok)
        expect(json_response).to have_key('variants')
      end

      it 'says whether the product has sold only when asked' do
        Spree::LineItem.create!(order: spree_orders(:empty), variant: product.default_variant, quantity: 1, price: 10)

        get :show, params: { id: product.prefixed_id }, as: :json
        expect(json_response).not_to have_key('sold')

        get :show, params: { id: product.prefixed_id, expand: 'sold' }, as: :json
        expect(json_response['sold']).to be(true)
      end
    end

    context 'with non-existent product' do
      it 'returns 404' do
        get :show, params: { id: 'prod_nonexistent' }, as: :json
        expect(response).to have_http_status(:not_found)
      end
    end
  end

  describe 'POST #create' do
    before { request.headers.merge!(headers) }

    let(:tax_category) { Spree::TaxCategory.create!(name: 'Tax Category 1') }
    let(:category1) { Spree::Category.create!(name: 'Category 1') }
    let(:category2) { Spree::Category.create!(name: 'Category 2') }

    it 'creates a minimal product' do
      expect {
        post :create, params: { name: 'Simple Product', price: '19.99' }, as: :json
      }.to change(Spree::Product, :count).by(1)

      expect(response).to have_http_status(:created)
      expect(json_response['name']).to eq('Simple Product')
    end

    context 'with full payload: multiple variants, multi-currency prices, categories, tags' do
      let(:product_params) do
        {
          name: 'Premium T-Shirt',
          description: 'A premium cotton t-shirt',
          status: 'draft',
          tax_category_id: tax_category.prefixed_id,
          category_ids: [category1.prefixed_id, category2.prefixed_id],
          tags: ['premium', 'cotton', 'summer'],
          slug: 'premium-t-shirt',
          meta_title: 'Premium T-Shirt',
          meta_description: 'Shop our premium cotton t-shirt',
          variants: [
            {
              sku: 'PREM-TEE-S',
              options: [{ name: 'size', value: 'Small' }],
              cost_price: '8.50',
              weight: 0.2,
              width: 30,
              height: 40,
              depth: 2,
              weight_unit: 'kg',
              dimensions_unit: 'cm',
              track_inventory: true,
              prices: [
                { currency: 'USD', amount: '29.99', compare_at_amount: '39.99' },
                { currency: 'EUR', amount: '27.99' },
                { currency: 'GBP', amount: '24.99' }
              ]
            },
            {
              sku: 'PREM-TEE-M',
              options: [{ name: 'size', value: 'Medium' }],
              weight: 0.22,
              track_inventory: true,
              prices: [
                { currency: 'USD', amount: '29.99' },
                { currency: 'EUR', amount: '27.99' },
                { currency: 'GBP', amount: '24.99' }
              ]
            },
            {
              sku: 'PREM-TEE-L',
              options: [{ name: 'size', value: 'Large' }],
              weight: 0.25,
              track_inventory: true,
              prices: [
                { currency: 'USD', amount: '31.99' },
                { currency: 'EUR', amount: '29.99' },
                { currency: 'GBP', amount: '26.99' }
              ]
            }
          ]
        }
      end

      it 'creates product with all nested data' do
        expect {
          post :create, params: product_params, as: :json
        }.to change(Spree::Product, :count).by(1)
                          .and change(Spree::Variant, :count).by(3) # 3 option variants

        expect(response).to have_http_status(:created)

        created = Spree::Product.find_by(name: 'Premium T-Shirt')
        expect(created).to be_present

        # Product attributes
        expect(created.description).to include('premium cotton')
        expect(created.status).to eq('draft')
        expect(created.slug).to eq('premium-t-shirt')
        expect(created.meta_title).to eq('Premium T-Shirt')
        expect(created.tax_category).to eq(tax_category)
        expect(created.tag_list).to match_array(['premium', 'cotton', 'summer'])
        expect(created.categories).to match_array([category1, category2])

        # Cost price now lives on the variant, not delegated from the product.
        small_variant = created.variants.find_by(sku: 'PREM-TEE-S')
        expect(small_variant.cost_price.to_f).to eq(8.50)

        # Variants
        expect(created.variants.count).to eq(3)

        small = created.variants.find_by(sku: 'PREM-TEE-S')
        expect(small).to be_present
        expect(small.weight.to_f).to eq(0.2)
        expect(small.width.to_f).to eq(30.0)
        expect(small.height.to_f).to eq(40.0)
        expect(small.depth.to_f).to eq(2.0)
        expect(small.option_values.first.label).to eq('Small')
        expect(small.option_values.first.option_type.name).to eq('size')

        # Multi-currency prices
        expect(small.prices.count).to be >= 3
        expect(small.prices.find_by(currency: 'USD').amount.to_f).to eq(29.99)
        expect(small.prices.find_by(currency: 'USD').compare_at_amount.to_f).to eq(39.99)
        expect(small.prices.find_by(currency: 'EUR').amount.to_f).to eq(27.99)
        expect(small.prices.find_by(currency: 'GBP').amount.to_f).to eq(24.99)

        medium = created.variants.find_by(sku: 'PREM-TEE-M')
        expect(medium).to be_present

        large = created.variants.find_by(sku: 'PREM-TEE-L')
        expect(large).to be_present
        expect(large.prices.find_by(currency: 'USD').amount.to_f).to eq(31.99)
        expect(large.prices.find_by(currency: 'GBP').amount.to_f).to eq(26.99)
      end

      # Variants are created in an after_create callback, so the response must
      # reflect them without a reload. Asserts on the RESPONSE BODY (not a DB
      # re-read) — the only assertion that guards the stale-response bug.
      it 'returns fresh variant_count and price in the create response' do
        post :create, params: product_params, as: :json

        expect(response).to have_http_status(:created)
        expect(json_response['variant_count']).to eq(3)
        expect(json_response['price']).to be_present
        expect(json_response['price']['amount'].to_f).to eq(29.99)
      end
    end

    context 'with variants built from options' do
      let!(:size) { Spree::OptionType.create!(name: 'size', label: 'Size', store: store) }
      let!(:color) { Spree::OptionType.create!(name: 'color', label: 'Color', kind: 'color_swatch', store: store) }

      it 'links the option type of a single variant' do
        post :create, params: { name: 'One Size Tee', variants: [{ options: [{ name: 'size', value: 'M' }] }] }, as: :json

        expect(response).to have_http_status(:created)
        expect(Spree::Product.find_by!(name: 'One Size Tee').option_types).to eq([size])
      end

      it 'links the product to every option type its variants use' do
        # Shaped as the dashboard's Variants card sends them.
        variants = %w[S M L].product(%w[Black White]).each_with_index.map do |(size_value, color_value), index|
          {
            position: index + 1,
            sku: '',
            weight: 0,
            options: [{ name: 'size', value: size_value }, { name: 'color', value: color_value }],
            prices: [{ currency: 'USD', amount: '20.00' }]
          }
        end

        post :create, params: { name: 'Matrix Tee', status: 'active', variants: variants }, as: :json

        expect(response).to have_http_status(:created)
        created = Spree::Product.find_by!(name: 'Matrix Tee')
        expect(created.option_types).to eq([size, color])
        expect(created.variants.count).to eq(6)
      end
    end

    context 'with invalid params' do
      it 'returns validation errors' do
        post :create, params: { name: '' }, as: :json

        expect(response).to have_http_status(:unprocessable_content)
        expect(json_response['error']['code']).to eq('validation_error')
        expect(json_response['error']).to have_key('details')
      end
    end

    context 'with inline custom fields' do
      let!(:material_definition) do
        Spree::CustomFieldDefinition.create!(
          label: 'Custom Field',
          storefront_visible: true,
          resource_type: 'Spree::Product',
          namespace: 'product',
          key: 'material',
          field_type: 'Spree::CustomFields::ShortText'
        )
      end
      let!(:waterproof_definition) do
        Spree::CustomFieldDefinition.create!(
          label: 'Custom Field',
          storefront_visible: true,
          resource_type: 'Spree::Product',
          namespace: 'product',
          key: 'waterproof',
          field_type: 'Spree::CustomFields::Boolean'
        )
      end

      it 'persists custom_fields inline on create' do
        expect {
          post :create, params: {
            name: 'Custom Fields Product',
            custom_fields: [
              { custom_field_definition_id: material_definition.prefixed_id, value: 'Cotton' },
              { custom_field_definition_id: waterproof_definition.prefixed_id, value: false }
            ]
          }, as: :json
        }.to change(Spree::Product, :count).by(1)
                                            .and change(Spree::CustomField, :count).by(2)

        expect(response).to have_http_status(:created)

        created = Spree::Product.find_by(name: 'Custom Fields Product')
        material = created.custom_fields.find_by(custom_field_definition: material_definition)
        waterproof = created.custom_fields.find_by(custom_field_definition: waterproof_definition)
        expect(material.value).to eq('Cotton')
        # Boolean custom_fields store the value as a serialized string ("f"/"t"
        # on SQLite). The dashboard reads them back via the API which casts.
        expect(waterproof.value).to be_in(['false', 'f', false])
      end

      it 'skips entries with a blank value on create' do
        expect {
          post :create, params: {
            name: 'Half-Filled Custom Fields',
            custom_fields: [
              { custom_field_definition_id: material_definition.prefixed_id, value: 'Cotton' },
              { custom_field_definition_id: waterproof_definition.prefixed_id, value: '' }
            ]
          }, as: :json
        }.to change(Spree::Product, :count).by(1)
                                            .and change(Spree::CustomField, :count).by(1)

        expect(response).to have_http_status(:created)
        created = Spree::Product.find_by(name: 'Half-Filled Custom Fields')
        expect(created.custom_fields.find_by(custom_field_definition: material_definition).value).to eq('Cotton')
        expect(created.custom_fields.find_by(custom_field_definition: waterproof_definition)).to be_nil
      end

      it 'skips entries with a missing custom_field_definition_id' do
        expect {
          post :create, params: {
            name: 'Custom Fields No Def',
            custom_fields: [
              { value: 'Orphan value' },
              { custom_field_definition_id: material_definition.prefixed_id, value: 'Silk' }
            ]
          }, as: :json
        }.to change(Spree::Product, :count).by(1)
                                            .and change(Spree::CustomField, :count).by(1)

        expect(response).to have_http_status(:created)
        created = Spree::Product.find_by(name: 'Custom Fields No Def')
        expect(created.custom_fields.find_by(custom_field_definition: material_definition).value).to eq('Silk')
      end

      it 'persists a Hash value for a JSON-typed custom field' do
        json_definition = Spree::CustomFieldDefinition.create!(
          label: 'Custom Field',
          storefront_visible: true,
          resource_type: 'Spree::Product',
          namespace: 'product',
          key: 'spec',
          field_type: 'Spree::CustomFields::Json'
        )

        post :create, params: {
          name: 'JSON Custom Field Product',
          custom_fields: [
            { custom_field_definition_id: json_definition.prefixed_id, value: { foo: 'bar', n: 1 } }
          ]
        }, as: :json

        expect(response).to have_http_status(:created)
        created = Spree::Product.find_by(name: 'JSON Custom Field Product')
        mf = created.custom_fields.find_by(custom_field_definition: json_definition)
        expect(mf).to be_present
        # Json custom_fields store the hash as serialized JSON. We only care
        # that the content survived strong-params (would be nil if dropped)
        # — the precise on-disk representation depends on the type.
        parsed = mf.value.is_a?(Hash) ? mf.value : JSON.parse(mf.value.to_s)
        expect(parsed).to include('foo' => 'bar')
      end

      it 'creates a simple product with media + variant stock items in one POST (regression for dashboard payload)' do
        # Mirrors the exact wire shape the dashboard ships from
        # `new.tsx` for a simple product with media + inventory:
        # - status, channels, custom_fields, media, variants[] with empty
        #   options + stock_levels routed to the default variant via apply_variants.
        blob1 = ActiveStorage::Blob.create_and_upload!(
          io: File.open(Spree::Core::Engine.root.join('spec', 'fixtures', 'thinking-cat.jpg')),
          filename: 'one.jpg',
          content_type: 'image/jpeg'
        )
        blob2 = ActiveStorage::Blob.create_and_upload!(
          io: File.open(Spree::Core::Engine.root.join('spec', 'fixtures', 'thinking-cat.jpg')),
          filename: 'two.jpg',
          content_type: 'image/jpeg'
        )
        location = Spree::StockLocation.create!(
          name: 'Location 2',
          country_code: 'US',
          state_code: 'NY',
          active: true,
          backorderable_default: true,
          propagate_all_variants: false
        )

        expect {
          post :create, params: {
            name: 'test product',
            status: 'active',
            media: [
              { signed_id: blob1.signed_id, alt: 'one', position: 1 },
              { signed_id: blob2.signed_id, alt: 'two', position: 2 }
            ],
            variants: [
              {
                position: 1, options: [], sku: '', weight: 0, track_inventory: true,
                stock_levels: [
                  { stock_location_id: location.prefixed_id, count_on_hand: 10, backorderable: false }
                ]
              }
            ]
          }, as: :json
        }.to change(Spree::Product, :count).by(1)
                                           .and change(Spree::Media, :count).by(2)

        expect(response).to have_http_status(:created)
        created = Spree::Product.find_by(name: 'test product')
        expect(created.media.count).to eq(2)
        expect(created.default_variant.stock_levels.find_by(stock_location: location).count_on_hand).to eq(10)
        # Simple product has exactly one variant — the default variant.
        expect(created.variants.count).to eq(1)
      end

      it 'attaches inline digital files to the new product' do
        blob = ActiveStorage::Blob.create_and_upload!(
          io: File.open(Spree::Core::Engine.root.join('spec', 'fixtures', 'thinking-cat.jpg')),
          filename: 'manual.pdf',
          content_type: 'application/pdf',
          service_name: Spree.private_storage_service_name
        )

        expect {
          post :create, params: {
            name: 'downloadable product',
            status: 'active',
            digital_assets: [{ signed_id: blob.signed_id, authorized_clicks: 5 }]
          }, as: :json
        }.to change(Spree::Product, :count).by(1).and change(Spree::DigitalAsset, :count).by(1)

        expect(response).to have_http_status(:created)
        created = Spree::Product.find_by(name: 'downloadable product')
        asset = created.digital_assets.last
        expect(asset.variant).to eq(created.default_variant)
        expect(asset.attachment).to be_attached
        expect(asset.authorized_clicks).to eq(5)
      end

      it 'refuses an inline digital file uploaded to public storage' do
        public_blob = ActiveStorage::Blob.create_and_upload!(
          io: File.open(Spree::Core::Engine.root.join('spec', 'fixtures', 'thinking-cat.jpg')),
          filename: 'manual.pdf',
          content_type: 'application/pdf'
        )
        allow(Spree).to receive(:private_storage_service_name).and_return(:private_bucket)

        expect {
          post :create, params: {
            name: 'wrong bucket product',
            digital_assets: [{ signed_id: public_blob.signed_id }]
          }, as: :json
        }.not_to change(Spree::DigitalAsset, :count)

        expect(response).to have_http_status(:unprocessable_content)
      end

      it 'returns 422 with field-level details for an unknown custom_field_definition_id' do
        expect {
          post :create, params: {
            name: 'Bad CF Product',
            custom_fields: [
              { custom_field_definition_id: 'cfdef_garbage', value: 'X' }
            ]
          }, as: :json
        }.not_to change(Spree::Product, :count)

        expect(response).to have_http_status(:unprocessable_content)
        expect(json_response['error']['code']).to eq('validation_error')
        expect(json_response['error']).to have_key('details')
      end
    end

    context 'with top-level prices (simple-product flow)' do
      it 'forwards prices to the auto-created default variant' do
        post :create, params: {
          name: 'Simple Product',
          prices: [
            { currency: 'USD', amount: '12.50' },
            { currency: 'EUR', amount: '11.00', compare_at_amount: '13.99' }
          ]
        }, as: :json

        expect(response).to have_http_status(:created)
        created = Spree::Product.find_by(name: 'Simple Product')
        usd = created.default_variant.prices.find_by(currency: 'USD')
        eur = created.default_variant.prices.find_by(currency: 'EUR')
        expect(usd.amount).to eq(12.50)
        expect(eur.amount).to eq(11.00)
        expect(eur.compare_at_amount).to eq(13.99)
      end

      # The Admin API contract is canonical decimal strings (`"29.99"`, period
      # decimal). Clients (the dashboard) normalize localized input
      # client-side before sending — the API is not asked to parse comma-vs-
      # period. See docs/plans/5.5-client-side-money-normalization.md.
      it 'accepts amounts as canonical decimal strings (symmetric with reads)' do
        post :create, params: {
          name: 'String Price Product',
          prices: [
            { currency: 'USD', amount: '29.99', compare_at_amount: '39.99' }
          ]
        }, as: :json

        expect(response).to have_http_status(:created)
        price = Spree::Product.find_by(name: 'String Price Product').default_variant.prices.find_by(currency: 'USD')
        expect(price.amount).to eq(29.99)
        expect(price.compare_at_amount).to eq(39.99)
      end
    end

    context 'with inline media' do
      let(:blob) do
        ActiveStorage::Blob.create_and_upload!(
          io: File.open(Spree::Core::Engine.root.join('spec', 'fixtures', 'thinking-cat.jpg')),
          filename: 'test-image.jpg',
          content_type: 'image/jpeg'
        )
      end

      it 'attaches media inline on create' do
        expect {
          post :create, params: {
            name: 'Product With Media',
            media: [
              { signed_id: blob.signed_id, alt: 'A cat thinking', position: 1 }
            ]
          }, as: :json
        }.to change(Spree::Product, :count).by(1)
                                           .and change(Spree::Media, :count).by(1)

        expect(response).to have_http_status(:created)

        created = Spree::Product.find_by(name: 'Product With Media')
        expect(created.media.count).to eq(1)
        media = created.media.first
        expect(media.alt).to eq('A cat thinking')
        expect(media.attachment).to be_attached
        expect(media.media_type).to eq('image')
      end

      it 'attaches an external video inline on create' do
        expect {
          post :create, params: {
            name: 'Product With Video',
            media: [
              {
                media_type: 'external_video',
                external_video_url: 'https://www.youtube.com/watch?v=dQw4w9WgXcQ',
                position: 1
              }
            ]
          }, as: :json
        }.to change(Spree::Media, :count).by(1)

        expect(response).to have_http_status(:created)

        media = Spree::Product.find_by(name: 'Product With Video').media.first
        expect(media.media_type).to eq('external_video')
        expect(media.attachment).not_to be_attached
        expect(media.external_video.provider).to eq('youtube')
      end

      it 'rejects an unknown media type' do
        expect {
          post :create, params: {
            name: 'Product Bad Type',
            media: [
              { signed_id: blob.signed_id, media_type: 'audio' }
            ]
          }, as: :json
        }.not_to change(Spree::Media, :count)

        expect(response).to have_http_status(:unprocessable_content)
      end
    end
  end

  describe 'PATCH #update' do
    before { request.headers.merge!(headers) }
    let(:category1) { Spree::Category.create!(name: 'Category 3') }
    let(:category2) { Spree::Category.create!(name: 'Category 4') }
    let(:tax_category) { Spree::TaxCategory.create!(name: 'Tax Category 2') }

    it 'updates basic product attributes' do
      patch :update, params: { id: product.prefixed_id, name: 'Updated Name' }, as: :json

      expect(response).to have_http_status(:ok)
      expect(json_response['name']).to eq('Updated Name')
      expect(product.reload.name).to eq('Updated Name')
    end

    it 'turns a product into a gift card' do
      patch :update, params: { id: product.prefixed_id, gift_card: true }, as: :json

      expect(response).to have_http_status(:ok)
      expect(json_response['gift_card']).to be(true)
      expect(product.reload.gift_card).to be(true)
      expect(product).not_to be_discountable
    end

    it "refuses to make a seller's product a gift card" do
      seller_product = spree_products(:cap).tap { |product| product.update!(seller: spree_sellers(:newcomer)) }

      patch :update, params: { id: seller_product.prefixed_id, gift_card: true }, as: :json

      expect(response).to have_http_status(:unprocessable_content)
      expect(seller_product.reload.gift_card).to be(false)
    end

    # A store whose language writes a comma decimal (nl, de, fr) must still
    # read the dashboard's canonical "49.50" as forty-nine fifty, and saving an
    # untouched price must not grow it by a power of ten.
    context 'when the request resolves a comma-decimal locale' do
      let(:variant) { product.default_variant }

      before { allow(controller).to receive(:current_locale).and_return('nl') }

      def save_price(amount)
        patch :update, params: {
          id: product.prefixed_id,
          variants: [{ id: variant.prefixed_id, prices: [{ currency: 'USD', amount: amount }] }]
        }, as: :json
        expect(response).to have_http_status(:ok), response.body
        variant.prices.base_prices.find_by(currency: 'USD').amount
      end

      it 'stores a canonical amount as written' do
        expect(save_price('49.50')).to eq(BigDecimal('49.50'))
      end

      it 'refuses an amount it would otherwise misread' do
        patch :update, params: {
          id: product.prefixed_id,
          variants: [{ id: variant.prefixed_id, prices: [{ currency: 'USD', amount: '1,599.99' }] }]
        }, as: :json

        expect(response).to have_http_status(:unprocessable_content)
        expect(json_response['error']['code']).to eq('invalid_money_format')
        expect(json_response['error']['details']).to have_key('amount')
      end

      it 'refuses an hs code with no digits on a nested variant and keeps the saved one' do
        variant.update!(hs_code: '85101000')

        patch :update, params: {
          id: product.prefixed_id,
          variants: [{ id: variant.prefixed_id, hs_code: 'ABCDEF' }]
        }, as: :json

        expect(response).to have_http_status(:unprocessable_content)
        expect(json_response['error']['details']).to have_key('hs_code')
        expect(variant.reload.hs_code).to eq('85101000')
      end

      it 'keeps a price stable across repeated saves of what the API returned' do
        save_price('99')
        returned = json_response['variants']&.first&.dig('prices')&.first&.dig('amount') ||
                   variant.prices.base_prices.find_by(currency: 'USD').amount.to_s

        expect(save_price(returned)).to eq(BigDecimal('99'))
        expect(save_price(variant.prices.base_prices.find_by(currency: 'USD').amount.to_s)).to eq(BigDecimal('99'))
      end
    end

    describe 'market availability' do
      let(:europe) do
        Spree::Market.create!(
          countries: [Spree::Country.by_iso('FR')],
          name: 'Market 1',
          currency: 'USD',
          default_locale: 'en',
          store: store
        )
      end

      it 'reads back what it writes' do
        patch :update, params: { id: product.prefixed_id, market_availability: 'all_except', market_ids: [europe.prefixed_id] }, as: :json

        expect(response).to have_http_status(:ok)
        expect(json_response['market_availability']).to eq('all_except')
        expect(json_response['market_ids']).to eq([europe.prefixed_id])
        expect(product.reload.available_in_market?(europe)).to be false
      end

      it 'reads an unrestricted product as all' do
        get :show, params: { id: product.prefixed_id }, as: :json

        expect(json_response['market_availability']).to eq('all')
        expect(json_response['market_ids']).to eq([])
      end

      it 'refuses a restricted mode without a market' do
        patch :update, params: { id: product.prefixed_id, market_availability: 'only', market_ids: [] }, as: :json

        expect(response).to have_http_status(:unprocessable_content)
        expect(product.reload.market_availability).to be_nil
      end

      it "does not attach another store's market" do
        foreign = Spree::Market.create!(
          countries: [Spree::Country.by_iso('DE')],
          name: 'Market 2',
          currency: 'USD',
          default_locale: 'en',
          store: spree_stores(:other)
        )

        patch :update, params: { id: product.prefixed_id, market_availability: 'only', market_ids: [foreign.prefixed_id] }, as: :json

        expect(response).to have_http_status(:unprocessable_content)
        expect(product.reload.market_ids).to be_empty
      end
    end

    it 'assigns a product type by prefixed id and returns it' do
      product_type = Spree::ProductType.create!(name: 'Baseball Cap 1', store: store)

      patch :update, params: { id: product.prefixed_id, product_type_id: product_type.prefixed_id }, as: :json

      expect(response).to have_http_status(:ok)
      expect(json_response['product_type_id']).to eq(product_type.prefixed_id)
      expect(product.reload.product_type).to eq(product_type)
    end

    it 'refuses a tax category from another store on a nested variant' do
      foreign = Spree::TaxCategory.create!(name: 'Tax Category 3', store: spree_stores(:other))
      variant = product.default_variant

      patch :update, params: {
        id: product.prefixed_id,
        variants: [{ id: variant.prefixed_id, tax_category_id: foreign.prefixed_id }]
      }, as: :json

      expect(response).to have_http_status(:not_found)
      expect(variant.reload[:tax_category_id]).to be_nil
    end

    it 'resolves the tax categories of several nested variants' do
      first_variant = Spree::Variant.create!(sku: 'SKU-2', prices: [{ currency: 'USD', amount: 19.99 }], product: product)
      second_variant = Spree::Variant.create!(sku: 'SKU-3', prices: [{ currency: 'USD', amount: 19.99 }], product: product)
      reduced = Spree::TaxCategory.create!(name: 'Tax Category 4', store: store)
      zero = Spree::TaxCategory.create!(name: 'Tax Category 5', store: store)

      patch :update, params: {
        id: product.prefixed_id,
        variants: [
          { id: first_variant.prefixed_id, tax_category_id: reduced.prefixed_id },
          { id: second_variant.prefixed_id, tax_category_id: zero.prefixed_id }
        ]
      }, as: :json

      expect(response).to have_http_status(:ok)
      expect(first_variant.reload[:tax_category_id]).to eq(reduced.id)
      expect(second_variant.reload[:tax_category_id]).to eq(zero.id)
    end

    it 'refuses a product type from another store' do
      product_type = Spree::ProductType.create!(name: 'Baseball Cap 2', store: spree_stores(:other))

      patch :update, params: { id: product.prefixed_id, product_type_id: product_type.prefixed_id }, as: :json

      expect(response).to have_http_status(:not_found)
      expect(product.reload.product_type).to be_nil
    end

    it 'clears the product type with null' do
      product.update!(product_type: Spree::ProductType.create!(name: 'Baseball Cap 3', store: store))

      patch :update, params: { id: product.prefixed_id, product_type_id: nil }, as: :json

      expect(response).to have_http_status(:ok)
      expect(product.reload.product_type).to be_nil
    end

    context 'with full payload: name, description, status, categories, tags, SEO, variants with multi-currency prices' do
      let!(:product_to_update) do
        spree_products(:shirt).tap do |p|
          p.option_types << Spree::OptionType.create!(name: 'fit', label: 'Fit')
          p.default_variant.update!(sku: 'OLD-SKU')
        end
      end

      let(:update_params) do
        {
          id: product_to_update.prefixed_id,
          name: 'Updated Premium Shirt',
          description: 'Updated description for the premium shirt',
          status: 'active',
          slug: 'updated-premium-shirt',
          meta_title: 'Updated Premium Shirt | Shop',
          meta_description: 'Buy the updated premium shirt',
          category_ids: [category1.prefixed_id, category2.prefixed_id],
          tags: ['updated', 'premium', 'new-arrival'],
          tax_category_id: tax_category.prefixed_id,
          variants: [
            {
              sku: 'UPD-SHIRT-S',
              options: [{ name: 'size', value: 'Small' }],
              weight: 0.3,
              track_inventory: true,
              hs_code: '6109.10',
              country_of_origin: 'bd',
              customs_description: 'Cotton t-shirt',
              prices: [
                { currency: 'USD', amount: '34.99', compare_at_amount: '49.99' },
                { currency: 'EUR', amount: '31.99' },
                { currency: 'GBP', amount: '28.99' }
              ]
            },
            {
              sku: 'UPD-SHIRT-XL',
              options: [{ name: 'size', value: 'XL' }],
              weight: 0.4,
              track_inventory: true,
              prices: [
                { currency: 'USD', amount: '36.99' },
                { currency: 'EUR', amount: '33.99' },
                { currency: 'GBP', amount: '30.99' }
              ]
            }
          ]
        }
      end

      it 'updates product with all nested data' do
        patch :update, params: update_params, as: :json

        expect(response).to have_http_status(:ok)

        updated = product_to_update.reload
        expect(updated.name).to eq('Updated Premium Shirt')
        expect(updated.status).to eq('active')
        expect(updated.slug).to eq('updated-premium-shirt')
        expect(updated.meta_title).to eq('Updated Premium Shirt | Shop')
        expect(updated.tax_category).to eq(tax_category)
        expect(updated.tag_list).to match_array(['updated', 'premium', 'new-arrival'])
        expect(updated.categories).to match_array([category1, category2])

        # Variants created
        small = updated.variants.find_by(sku: 'UPD-SHIRT-S')
        expect(small).to be_present
        expect(small.weight.to_f).to eq(0.3)
        expect(small.option_values.first.label).to eq('Small')

        # Customs classification rides inline with the variant — this is the
        # path the dashboard's product Save uses, not the nested variants
        # endpoint — and lands normalized.
        expect(small.hs_code).to eq('610910')
        expect(small.country_of_origin).to eq('BD')
        expect(small.customs_description).to eq('Cotton t-shirt')

        # Multi-currency prices on small variant
        expect(small.prices.find_by(currency: 'USD').amount.to_f).to eq(34.99)
        expect(small.prices.find_by(currency: 'USD').compare_at_amount.to_f).to eq(49.99)
        expect(small.prices.find_by(currency: 'EUR').amount.to_f).to eq(31.99)
        expect(small.prices.find_by(currency: 'GBP').amount.to_f).to eq(28.99)

        xl = updated.variants.find_by(sku: 'UPD-SHIRT-XL')
        expect(xl).to be_present
        expect(xl.prices.find_by(currency: 'GBP').amount.to_f).to eq(30.99)
      end

      it 'carries the carton packing chain inline with the variant' do
        carton = Spree::PackageType.create!(name: 'Package type 1', store: store, kind: 'carton')

        patch :update, params: {
          id: product_to_update.prefixed_id,
          variants: [
            {
              sku: 'UPD-SHIRT-S',
              options: [{ name: 'size', value: 'Small' }],
              carton_package_type_id: carton.prefixed_id,
              units_per_carton: 12,
              carton_weight: '9.5',
              cartons_per_pallet: 40
            }
          ]
        }, as: :json

        expect(response).to have_http_status(:ok)

        # The inline list is the path the dashboard's product Save uses; the
        # nested variants endpoint proves nothing about it.
        small = product_to_update.reload.variants.find_by(sku: 'UPD-SHIRT-S')
        expect(small.carton_package_type).to eq(carton)
        expect(small.units_per_carton).to eq(12)
        expect(small.cartons_per_pallet).to eq(40)
        expect(small.units_per_pallet).to eq(480)
      end
    end

    context 'with collection_ids' do
      let!(:manual_collection) { Spree::Collection.create!(name: 'Collection 1', store: store) }

      it 'assigns manual collections via prefixed IDs' do
        patch :update, params: {
          id: product.prefixed_id,
          collection_ids: [manual_collection.prefixed_id]
        }, as: :json

        expect(response).to have_http_status(:ok)
        expect(product.reload.collections).to eq([manual_collection])
      end

      it 'hand-picks the product into a collection with rules' do
        ruled = Spree::Collection.create!(
          name: 'Automatic Collection 1',
          automatic: true,
          rules_match_policy: 'all',
          store: store
        )
        Spree::CollectionRules::Tag.create!(collection: ruled, value: 'nothing-matches')

        patch :update, params: {
          id: product.prefixed_id,
          collection_ids: [manual_collection.prefixed_id, ruled.prefixed_id]
        }, as: :json

        expect(response).to have_http_status(:ok)
        expect(product.reload.collections).to contain_exactly(manual_collection, ruled)
        expect(product.product_collections.map(&:source).uniq).to eq(['manual'])
      end

      it 'keeps rule-matched memberships it does not name' do
        ruled = Spree::Collection.create!(
          name: 'Automatic Collection 2',
          automatic: true,
          rules_match_policy: 'all',
          store: store
        )
        Spree::ProductCollection.create!(collection: ruled, product: product, position: 1, source: 'rule')

        patch :update, params: { id: product.prefixed_id, collection_ids: [manual_collection.prefixed_id] }, as: :json

        expect(response).to have_http_status(:ok)
        expect(product.reload.collections).to contain_exactly(manual_collection, ruled)
      end

      it 'reads back only the hand-picked collections' do
        ruled = Spree::Collection.create!(
          name: 'Automatic Collection 3',
          automatic: true,
          rules_match_policy: 'all',
          store: store
        )
        Spree::ProductCollection.create!(collection: ruled, product: product, position: 1, source: 'rule')
        Spree::ProductCollection.create!(collection: manual_collection, product: product, position: 1, source: 'manual')

        get :show, params: { id: product.prefixed_id }, as: :json

        expect(json_response['collection_ids']).to eq([manual_collection.prefixed_id])
      end

      it "ignores a collection that belongs to another store" do
        foreign = Spree::Collection.create!(name: 'Collection 2', store: spree_stores(:other))

        patch :update, params: {
          id: product.prefixed_id,
          collection_ids: [manual_collection.prefixed_id, foreign.prefixed_id]
        }, as: :json

        expect(response).to have_http_status(:ok)
        expect(product.reload.collections).to eq([manual_collection])
      end
    end

    context 'with category_ids' do
      it 'assigns categories via prefixed IDs' do
        patch :update, params: {
          id: product.prefixed_id,
          category_ids: [category1.prefixed_id, category2.prefixed_id]
        }, as: :json

        expect(response).to have_http_status(:ok)
        expect(product.reload.categories).to match_array([category1, category2])
      end

      it 'replaces existing categories' do
        product.categories << category1
        patch :update, params: {
          id: product.prefixed_id,
          category_ids: [category2.prefixed_id]
        }, as: :json

        expect(response).to have_http_status(:ok)
        expect(product.reload.categories).to eq([category2])
      end

      it 'clears categories when empty array' do
        product.categories << category1
        patch :update, params: {
          id: product.prefixed_id,
          category_ids: []
        }, as: :json

        expect(response).to have_http_status(:ok)
        expect(product.reload.categories).to be_empty
      end

      it 'ignores a category that belongs to another store' do
        foreign_category = Spree::Category.create!(name: 'Category 5', store: spree_stores(:other))

        patch :update, params: {
          id: product.prefixed_id,
          category_ids: [category1.prefixed_id, foreign_category.prefixed_id]
        }, as: :json

        expect(response).to have_http_status(:ok)
        expect(product.reload.categories).to include(category1)
        expect(product.reload.categories).not_to include(foreign_category)
      end

      it 'patches an inline digital asset by id without duplicating it' do
        asset = Spree::DigitalAsset.create!(
          attachment: attachable_fixture('thinking-cat.jpg'),
          variant: product.default_variant,
          authorized_clicks: 2
        )

        expect {
          patch :update, params: {
            id: product.prefixed_id,
            digital_assets: [{ id: asset.prefixed_id, authorized_clicks: 9 }]
          }, as: :json
        }.not_to change(Spree::DigitalAsset, :count)

        expect(response).to have_http_status(:ok)
        expect(asset.reload.authorized_clicks).to eq(9)
      end
    end

    context 'with tags' do
      it 'updates product tags' do
        patch :update, params: { id: product.prefixed_id, tags: ['new-tag', 'sale'] }, as: :json

        expect(response).to have_http_status(:ok)
        expect(product.reload.tag_list).to match_array(['new-tag', 'sale'])
      end
    end

    context 'with product_publications' do
      let!(:pos_channel)       { Spree::Channel.create!(store: store, code: 'pos', name: 'POS') }
      let!(:wholesale_channel) { Spree::Channel.create!(store: store, code: 'wholesale', name: 'Wholesale') }
      let(:default_channel)    { store.default_channel }
      let!(:existing_publication) do
        product.product_publications.find_by(channel: default_channel) ||
          product.product_publications.create!(channel: default_channel)
      end

      it 'attaches a new channel via product_publications' do
        patch :update, params: {
          id: product.prefixed_id,
          product_publications: [
            { channel_id: default_channel.prefixed_id },
            { channel_id: pos_channel.prefixed_id }
          ]
        }, as: :json

        expect(response).to have_http_status(:ok)
        expect(product.reload.channels).to contain_exactly(default_channel, pos_channel)
      end

      it 'is idempotent when re-submitting an existing channel by channel_id' do
        patch :update, params: {
          id: product.prefixed_id,
          product_publications: [{ channel_id: default_channel.prefixed_id }]
        }, as: :json

        expect(response).to have_http_status(:ok)
        expect(product.reload.product_publications.where(channel_id: default_channel.id).pluck(:id))
          .to eq([existing_publication.id])
      end

      it 'detaches every channel when given an empty array' do
        product.product_publications.create!(channel: pos_channel)

        patch :update, params: {
          id: product.prefixed_id,
          product_publications: []
        }, as: :json

        expect(response).to have_http_status(:ok)
        expect(product.reload.product_publications).to be_empty
      end

      it 'persists the published_at window submitted with the channel' do
        freeze_time do
          future = 2.days.from_now.change(usec: 0)

          patch :update, params: {
            id: product.prefixed_id,
            product_publications: [
              { channel_id: default_channel.prefixed_id, published_at: future.iso8601 },
              { channel_id: wholesale_channel.prefixed_id }
            ]
          }, as: :json

          expect(response).to have_http_status(:ok)
          publication = product.reload.product_publications.find_by(channel: default_channel)
          expect(publication.published_at).to be_within(1.second).of(future)
        end
      end

      it 'removes channels absent from the payload' do
        product.product_publications.create!(channel: pos_channel)

        patch :update, params: {
          id: product.prefixed_id,
          product_publications: [{ channel_id: default_channel.prefixed_id }]
        }, as: :json

        expect(response).to have_http_status(:ok)
        expect(product.reload.channels).to contain_exactly(default_channel)
      end

      it 'returns not found for a channel that belongs to another store and changes nothing' do
        foreign_channel = Spree::Channel.create!(name: 'Channel 4', store: spree_stores(:other), code: 'foreign')

        patch :update, params: {
          id: product.prefixed_id,
          product_publications: [
            { channel_id: pos_channel.prefixed_id },
            { channel_id: foreign_channel.prefixed_id }
          ]
        }, as: :json

        expect(response).to have_http_status(:not_found)
        expect(product.reload.channels).not_to include(pos_channel, foreign_channel)
      end

      it 'changes no publication when the product does not save' do
        patch :update, params: { id: product.prefixed_id, name: '', publications: [] }, as: :json

        expect(response).to have_http_status(:unprocessable_content)
        expect(product.reload.product_publications).not_to be_empty
      end

      it 'takes the set as `publications` and expands it under that name' do
        patch :update, params: {
          id: product.prefixed_id, expand: 'publications', publications: [{ channel_id: pos_channel.prefixed_id }]
        }, as: :json

        expect(response).to have_http_status(:ok)
        expect(json_response['publications'].pluck('channel_id')).to eq([pos_channel.prefixed_id])
        expect(product.reload.channels).to contain_exactly(pos_channel)
      end
    end

    context 'when a one-variant product is given an option' do
      let!(:size) { Spree::OptionType.create!(name: 'size', label: 'Size', store: store) }

      it 'links the product to the option type' do
        patch :update, params: {
          id: product.prefixed_id,
          variants: [
            { id: product.default_variant.prefixed_id, options: [{ name: 'size', value: 'S' }] }
          ]
        }, as: :json

        expect(response).to have_http_status(:ok)
        expect(product.reload.option_types).to eq([size])
      end
    end

    context 'with invalid params' do
      it 'returns validation errors' do
        patch :update, params: { id: product.prefixed_id, name: '' }, as: :json

        expect(response).to have_http_status(:unprocessable_content)
        expect(json_response['error']['code']).to eq('validation_error')
      end
    end

    context 'with nested stock_levels updates' do
      let!(:stock_location) { spree_stock_locations(:shop) }
      let!(:variant_to_update) do
        Spree::Variant.create!(
          sku: 'SKU-4',
          prices: [{ currency: 'USD', amount: 19.99 }],
          product: product
        )
      end
      let!(:stock_level) do
        Spree::StockLevel.create!(variant: variant_to_update, stock_location: stock_location, count_on_hand: 5, backorderable: false)
      end

      it 'updates count_on_hand and backorderable per location' do
        patch :update, params: {
          id: product.prefixed_id,
          variants: [
            {
              id: variant_to_update.prefixed_id,
              stock_levels: [
                {
                  stock_location_id: stock_location.prefixed_id,
                  count_on_hand: 42,
                  backorderable: true
                }
              ]
            }
          ]
        }, as: :json

        expect(response).to have_http_status(:ok)
        stock_level.reload
        expect(stock_level.count_on_hand).to eq(42)
        expect(stock_level.backorderable).to be true
      end
    end

    context 'with inline custom fields' do
      let!(:material_definition) do
        Spree::CustomFieldDefinition.create!(
          label: 'Custom Field',
          storefront_visible: true,
          resource_type: 'Spree::Product',
          namespace: 'product',
          key: 'material',
          field_type: 'Spree::CustomFields::ShortText'
        )
      end
      let!(:fit_definition) do
        Spree::CustomFieldDefinition.create!(
          label: 'Custom Field',
          storefront_visible: true,
          resource_type: 'Spree::Product',
          namespace: 'product',
          key: 'fit',
          field_type: 'Spree::CustomFields::ShortText'
        )
      end
      let!(:waterproof_definition) do
        Spree::CustomFieldDefinition.create!(
          label: 'Custom Field',
          storefront_visible: true,
          resource_type: 'Spree::Product',
          namespace: 'product',
          key: 'waterproof',
          field_type: 'Spree::CustomFields::Boolean'
        )
      end

      it 'creates new custom field values on PATCH' do
        expect {
          patch :update, params: {
            id: product.prefixed_id,
            custom_fields: [
              { custom_field_definition_id: material_definition.prefixed_id, value: 'Wool' }
            ]
          }, as: :json
        }.to change(Spree::CustomField, :count).by(1)

        expect(response).to have_http_status(:ok)
        custom_field = product.custom_fields.find_by(custom_field_definition: material_definition)
        expect(custom_field.value).to eq('Wool')
      end

      it 'upserts an existing custom field value by definition id' do
        existing = product.custom_fields.create!(
          custom_field_definition: material_definition,
          value: 'Cotton'
        )

        patch :update, params: {
          id: product.prefixed_id,
          custom_fields: [
            { custom_field_definition_id: material_definition.prefixed_id, value: 'Polyester' }
          ]
        }, as: :json

        expect(response).to have_http_status(:ok)
        expect(existing.reload.value).to eq('Polyester')
        expect(product.custom_fields.where(custom_field_definition: material_definition).count).to eq(1)
      end

      it 'leaves unrelated custom fields untouched on partial PATCH' do
        product.custom_fields.create!(custom_field_definition: material_definition, value: 'Cotton')
        product.custom_fields.create!(custom_field_definition: fit_definition, value: 'Regular')

        patch :update, params: {
          id: product.prefixed_id,
          custom_fields: [
            { custom_field_definition_id: fit_definition.prefixed_id, value: 'Slim' }
          ]
        }, as: :json

        expect(response).to have_http_status(:ok)
        expect(product.custom_fields.count).to eq(2)
        expect(product.custom_fields.find_by(custom_field_definition: material_definition).value).to eq('Cotton')
        expect(product.custom_fields.find_by(custom_field_definition: fit_definition).value).to eq('Slim')
      end

      it 'destroys an existing custom field when value is blank on PATCH' do
        existing = product.custom_fields.create!(
          custom_field_definition: material_definition,
          value: 'Cotton'
        )

        expect {
          patch :update, params: {
            id: product.prefixed_id,
            custom_fields: [
              { custom_field_definition_id: material_definition.prefixed_id, value: '' }
            ]
          }, as: :json
        }.to change(Spree::CustomField, :count).by(-1)

        expect(response).to have_http_status(:ok)
        expect(Spree::CustomField.find_by(id: existing.id)).to be_nil
      end

      it 'persists a Boolean false value instead of treating it as blank' do
        existing = product.custom_fields.create!(
          custom_field_definition: waterproof_definition,
          value: true
        )

        expect {
          patch :update, params: {
            id: product.prefixed_id,
            custom_fields: [
              { custom_field_definition_id: waterproof_definition.prefixed_id, value: false }
            ]
          }, as: :json
        }.not_to change(Spree::CustomField, :count)

        expect(response).to have_http_status(:ok)
        # Boolean custom_fields store as a stringified value; the entry should
        # still exist with the new false value.
        expect(existing.reload.value).to be_in(['false', 'f', false])
      end

      it 'skips entries with a blank custom_field_definition_id' do
        expect {
          patch :update, params: {
            id: product.prefixed_id,
            custom_fields: [
              { value: 'Orphan' },
              { custom_field_definition_id: material_definition.prefixed_id, value: 'Linen' }
            ]
          }, as: :json
        }.to change(Spree::CustomField, :count).by(1)

        expect(response).to have_http_status(:ok)
        expect(product.custom_fields.find_by(custom_field_definition: material_definition).value).to eq('Linen')
      end

      it 'accepts a raw (non-prefixed) custom_field_definition_id' do
        patch :update, params: {
          id: product.prefixed_id,
          custom_fields: [
            { custom_field_definition_id: material_definition.id, value: 'Velvet' }
          ]
        }, as: :json

        expect(response).to have_http_status(:ok)
        expect(product.custom_fields.find_by(custom_field_definition: material_definition).value).to eq('Velvet')
      end
    end

    context 'with inline media' do
      let(:blob) do
        ActiveStorage::Blob.create_and_upload!(
          io: File.open(Spree::Core::Engine.root.join('spec', 'fixtures', 'thinking-cat.jpg')),
          filename: 'test-image.jpg',
          content_type: 'image/jpeg'
        )
      end

      it 'creates a new media item from a signed_id' do
        expect {
          patch :update, params: {
            id: product.prefixed_id,
            media: [
              { signed_id: blob.signed_id, alt: 'A cat', position: 1 }
            ]
          }, as: :json
        }.to change(Spree::Media, :count).by(1)

        expect(response).to have_http_status(:ok)
        media = product.media.find_by(alt: 'A cat')
        expect(media).to be_present
        expect(media.attachment).to be_attached
      end

      it 'patches an existing media item by id' do
        existing = product.media.build(alt: 'Old', position: 1, type: 'Spree::Media')
        existing.attachment.attach(blob)
        existing.save!

        patch :update, params: {
          id: product.prefixed_id,
          media: [
            { id: existing.prefixed_id, alt: 'New alt text', position: 5 }
          ]
        }, as: :json

        expect(response).to have_http_status(:ok)
        existing.reload
        expect(existing.alt).to eq('New alt text')
        expect(existing.position).to eq(5)
      end

      it 'assigns variant_ids when patching an existing media item' do
        variant = Spree::Variant.create!(sku: 'SKU-5', prices: [{ currency: 'USD', amount: 19.99 }], product: product)
        existing = product.media.build(alt: 'Variant linked', position: 1, type: 'Spree::Media')
        existing.attachment.attach(blob)
        existing.save!

        patch :update, params: {
          id: product.prefixed_id,
          media: [
            { id: existing.prefixed_id, variant_ids: [variant.prefixed_id] }
          ]
        }, as: :json

        expect(response).to have_http_status(:ok)
        expect(existing.reload.variant_ids).to include(variant.id)
      end

      it 'leaves persisted media untouched when omitted from the payload' do
        kept = product.media.build(alt: 'Kept', position: 1, type: 'Spree::Media')
        kept.attachment.attach(blob)
        kept.save!

        expect {
          patch :update, params: {
            id: product.prefixed_id,
            media: [
              { signed_id: blob.signed_id, alt: 'New entry', position: 2 }
            ]
          }, as: :json
        }.to change(Spree::Media, :count).by(1)

        expect(response).to have_http_status(:ok)
        expect(product.media.where(id: kept.id)).to exist
        expect(kept.reload.alt).to eq('Kept')
      end
    end
  end

  describe 'DELETE #destroy' do
    subject { delete :destroy, params: { id: product.prefixed_id }, as: :json }

    before { request.headers.merge!(headers) }

    it 'soft-deletes the product' do
      subject

      expect(response).to have_http_status(:no_content)
      expect(product.reload.deleted_at).not_to be_nil
    end

    it 'announces the product leaving every price list it was on', events: true do
      Spree::Variant.create!(sku: 'SKU-6', prices: [{ currency: 'USD', amount: 19.99 }], product: product)
      price_lists = Array.new(2) { Spree::PriceList.create!(name: "Price List #{SecureRandom.hex(3)}", store: store) }
      price_lists.each { |price_list| price_list.add_products([product.id]) }
      published = []
      handler = ->(event) { published << event.payload }
      # Activated before subscribing, so the app's own subscribers stay
      # registered for the specs that run after this one.
      Spree::Events.activate!
      Spree::Events.subscribe('price_list_product.deleted', handler, async: false)

      subject

      expect(response).to have_http_status(:no_content)
      expect(published.pluck('price_list_id')).to match_array(price_lists.map(&:prefixed_id))
      expect(published.pluck('product_id').uniq).to eq([product.prefixed_id])
    ensure
      Spree::Events.unsubscribe('price_list_product.deleted', handler) if handler
    end
  end

  # Closing a review a seller opened
  # (docs/plans/6.0-seller-product-submission.md).
  describe 'reviewing a submitted product' do
    let(:submitted) { spree_products(:cap).tap { |product| product.update!(status: 'proposed') } }

    before { request.headers.merge!(headers) }

    it 'approves it onto sale' do
      patch :approve, params: { id: submitted.prefixed_id }, as: :json

      expect(response).to have_http_status(:ok)
      expect(submitted.reload).to be_active
    end

    it 'rejects it with a reason the seller can read' do
      patch :reject, params: { id: submitted.prefixed_id, reason: 'Photos are too dark' }, as: :json

      expect(response).to have_http_status(:ok)
      expect(submitted.reload).to be_rejected
      expect(submitted.rejection_reason).to eq('Photos are too dark')
    end

    it 'refuses to approve a product nobody submitted' do
      draft = spree_products(:belt).tap { |product| product.update!(status: 'draft') }

      patch :approve, params: { id: draft.prefixed_id }, as: :json

      expect(response).to have_http_status(:unprocessable_content)
      expect(draft.reload).to be_draft
    end
  end

  # One product's status, moved through its workflow so its event fires.
  describe 'moving one product\'s status' do
    before { request.headers.merge!(headers) }

    it 'activates a draft and publishes the event' do
      draft = spree_products(:cap).tap { |product| product.update!(status: 'draft') }
      expect_any_instance_of(Spree::Product).to receive(:publish_event).with('product.activated')

      patch :activate, params: { id: draft.prefixed_id }, as: :json

      expect(response).to have_http_status(:ok)
      expect(draft.reload).to be_active
    end

    # A retried request must not tell every webhook subscriber twice.
    it 'answers a product already in that status without publishing again' do
      active = spree_products(:cap).tap { |product| product.update!(status: 'active') }
      expect_any_instance_of(Spree::Product).not_to receive(:publish_event)

      patch :activate, params: { id: active.prefixed_id }, as: :json

      expect(response).to have_http_status(:ok)
    end

    it 'refuses a product awaiting review' do
      submitted = spree_products(:cap).tap { |product| product.update!(status: 'proposed') }

      patch :archive, params: { id: submitted.prefixed_id }, as: :json

      expect(response).to have_http_status(:unprocessable_content)
      expect(submitted.reload.status).to eq('proposed')
    end
  end

  # `proposed` and `rejected` are review outcomes, reached through the
  # approve/reject workflows. A status naming one in an ordinary update is
  # dropped rather than written, so a product cannot be pushed into or out of
  # review by editing a field.
  describe 'assigning a review status directly' do
    let!(:draft_product) { spree_products(:cap).tap { |product| product.update!(status: 'draft') } }

    before { request.headers.merge!(headers) }

    it 'ignores proposed' do
      patch :update, params: { id: draft_product.prefixed_id, status: 'proposed' }, as: :json

      expect(response).to have_http_status(:ok)
      expect(draft_product.reload).to be_draft
    end

    it 'ignores rejected' do
      patch :update, params: { id: draft_product.prefixed_id, status: 'rejected' }, as: :json

      expect(response).to have_http_status(:ok)
      expect(draft_product.reload).to be_draft
    end

    it 'still writes the statuses an operator does assign' do
      patch :update, params: { id: draft_product.prefixed_id, status: 'active' }, as: :json

      expect(response).to have_http_status(:ok)
      expect(draft_product.reload).to be_active
    end
  end

  describe 'POST #clone' do
    subject { post :clone, params: { id: product.prefixed_id }, as: :json }

    before { request.headers.merge!(headers) }

    # The copy of a variant fails validation when its stock location also adds a
    # level for every new variant by itself.
    before { spree_stock_locations(:warehouse).update!(propagate_all_variants: false) }

    it 'clones the product' do
      expect { subject }.to change(Spree::Product, :count).by(1)

      expect(response).to have_http_status(:created)
      expect(json_response['name']).to include('COPY OF')
    end
  end

  describe 'POST #bulk_status_update' do
    let!(:second_product) { spree_products(:cap).tap { |product| product.update!(status: 'draft') } }
    let(:other_store) { spree_stores(:other) }
    let!(:other_store_product) { spree_products(:elsewhere).tap { |product| product.update!(status: 'active') } }

    before { request.headers.merge!(headers) }

    it 'updates status across the listed products and returns the count' do
      post :bulk_status_update, params: {
        ids: [product.prefixed_id, second_product.prefixed_id],
        status: 'archived'
      }, as: :json

      expect(response).to have_http_status(:ok)
      expect(json_response).to eq('product_count' => 2, 'status' => 'archived')
      expect(product.reload.status).to eq('archived')
      expect(second_product.reload.status).to eq('archived')
    end

    it 'regenerates the product feeds' do
      data_feed = Spree::DataFeed::Google.create!(name: 'test', active: true, store: store)

      expect { post :bulk_status_update, params: { ids: [product.prefixed_id], status: 'archived' }, as: :json }.
        to have_enqueued_job(Spree::DataFeeds::GenerateJob).with(data_feed.id, kind_of(Time))
    end

    it 'accepts raw integer IDs alongside prefixed IDs' do
      post :bulk_status_update, params: {
        ids: [product.id.to_s, second_product.prefixed_id],
        status: 'active'
      }, as: :json

      expect(response).to have_http_status(:ok)
      expect(json_response['product_count']).to eq(2)
      expect(product.reload.status).to eq('active')
      expect(second_product.reload.status).to eq('active')
    end

    it 'silently drops products from other stores' do
      post :bulk_status_update, params: {
        ids: [product.prefixed_id, other_store_product.prefixed_id],
        status: 'archived'
      }, as: :json

      expect(response).to have_http_status(:ok)
      expect(json_response['product_count']).to eq(1)
      expect(product.reload.status).to eq('archived')
      expect(other_store_product.reload.status).to eq('active')
    end

    it 'returns 0 when none of the IDs are reachable' do
      post :bulk_status_update, params: {
        ids: [other_store_product.prefixed_id],
        status: 'archived'
      }, as: :json

      expect(response).to have_http_status(:ok)
      expect(json_response).to eq('product_count' => 0, 'status' => 'archived')
      expect(other_store_product.reload.status).to eq('active')
    end

    it 'is a no-op when ids is empty' do
      post :bulk_status_update, params: { ids: [], status: 'archived' }, as: :json

      expect(response).to have_http_status(:ok)
      expect(json_response).to eq('product_count' => 0, 'status' => 'archived')
    end

    it 'rejects an omitted ids param with 422' do
      post :bulk_status_update, params: { status: 'archived' }, as: :json

      expect(response).to have_http_status(:unprocessable_content)
      expect(json_response.dig('error', 'code')).to eq('missing_ids')
    end

    it 'rejects an invalid status with 422' do
      post :bulk_status_update, params: {
        ids: [product.prefixed_id], status: 'bogus'
      }, as: :json

      expect(response).to have_http_status(:unprocessable_content)
      expect(product.reload.status).not_to eq('bogus')
    end

    it 'rejects a missing status with 422' do
      post :bulk_status_update, params: { ids: [product.prefixed_id] }, as: :json

      expect(response).to have_http_status(:unprocessable_content)
    end

    # Asserts the reindex job is enqueued once per affected product.
    it 'reindexes products' do
      allow_any_instance_of(Spree::Product).to receive(:search_indexing_enabled?).and_return(true)

      expect do
        post :bulk_status_update, params: {
          ids: [product.prefixed_id, second_product.prefixed_id], status: 'archived'
        }, as: :json
      end.to have_enqueued_job(Spree::SearchProvider::IndexJob).exactly(2).times
    end

    # Legacy spec sweeps every state machine state and asserts the row flips
    # to `active`. Port verbatim — the destination is `active` here (the API's
    # earlier sweep targeted each status as the *destination*, which only
    # covers the validator). This version covers the actual transition.
    shared_examples 'updates status to active' do |from_status|
      let(:status) { from_status }

      it "updates status to active" do
        product.update!(status: from_status)

        post :bulk_status_update, params: {
          ids: [product.prefixed_id], status: 'active'
        }, as: :json

        expect(response).to have_http_status(:ok)
        expect(product.reload.active?).to be(true)
      end
    end

    # Review statuses are excluded: leaving review is `approve`/`reject`,
    # which records who decided, and a bulk write records nobody
    # (docs/plans/6.0-seller-product-submission.md).
    (Spree::Product.statuses - Spree::Product::REVIEW_STATUSES).each do |from_status|
      context "when product is in #{from_status} status" do
        it_behaves_like 'updates status to active', from_status
      end
    end

    Spree::Product::REVIEW_STATUSES.each do |review_status|
      context "when product is in #{review_status} status" do
        it 'leaves it in review and reports it skipped' do
          product.update!(status: review_status)

          post :bulk_status_update, params: {
            ids: [product.prefixed_id], status: 'active'
          }, as: :json

          expect(response).to have_http_status(:ok)
          expect(product.reload.status).to eq(review_status)
          expect(json_response).to include(
            'product_count' => 0, 'skipped_in_review_count' => 1
          )
        end
      end
    end
  end

  describe 'POST #bulk_add_to_collections' do
    let!(:collection) { Spree::Collection.create!(name: 'Collection 3', store: store) }
    let!(:other_collection) { Spree::Collection.create!(name: 'Collection 4', store: store) }
    let!(:second_product) { spree_products(:cap) }

    before { request.headers.merge!(headers) }

    it 'adds every product to every collection' do
      post :bulk_add_to_collections, params: {
        ids: [product.prefixed_id, second_product.prefixed_id],
        collection_ids: [collection.prefixed_id, other_collection.prefixed_id]
      }, as: :json

      expect(response).to have_http_status(:ok)
      expect(json_response).to eq('product_count' => 2, 'collection_count' => 2)
      expect(product.reload.collections).to include(collection, other_collection)
      expect(second_product.reload.collections).to include(collection, other_collection)
    end

    it 'silently ignores collections from other stores' do
      foreign_collection = Spree::Collection.create!(name: 'Collection 5', store: spree_stores(:other))

      post :bulk_add_to_collections, params: {
        ids: [product.prefixed_id],
        collection_ids: [collection.prefixed_id, foreign_collection.prefixed_id]
      }, as: :json

      expect(response).to have_http_status(:ok)
      expect(json_response['collection_count']).to eq(1)
      expect(product.reload.collections).to include(collection)
      expect(product.reload.collections).not_to include(foreign_collection)
    end

    it 'hand-picks products into a collection with rules' do
      ruled = Spree::Collection.create!(name: 'Automatic Collection 4', automatic: true, rules_match_policy: 'all', store: store)
      Spree::CollectionRules::Tag.create!(collection: ruled, value: 'nothing-matches')

      post :bulk_add_to_collections, params: {
        ids: [product.prefixed_id],
        collection_ids: [collection.prefixed_id, ruled.prefixed_id]
      }, as: :json

      expect(response).to have_http_status(:ok)
      expect(json_response['collection_count']).to eq(2)
      expect(Spree::ProductCollection.find_by(collection: ruled, product: product).source).to eq('manual')
    end

    it 'silently drops products from other stores' do
      other_store_product = Spree::Product.create!(
        name: 'Product 2',
        sku: 'PRODUCT-2',
        status: 'active',
        prices: [{ currency: 'USD', amount: 19.99 }],
        store: spree_stores(:other)
      )

      post :bulk_add_to_collections, params: {
        ids: [product.prefixed_id, other_store_product.prefixed_id],
        collection_ids: [collection.prefixed_id]
      }, as: :json

      expect(response).to have_http_status(:ok)
      expect(json_response['product_count']).to eq(1)
      expect(other_store_product.reload.collections).to be_empty
    end

    it 'returns 422 when ids is missing' do
      post :bulk_add_to_collections, params: { collection_ids: [collection.prefixed_id] }, as: :json
      expect(response).to have_http_status(:unprocessable_content)
    end
  end

  describe 'POST #bulk_remove_from_collections' do
    let!(:collection) { Spree::Collection.create!(name: 'Collection 6', store: store) }
    let!(:second_product) { spree_products(:cap) }

    before do
      request.headers.merge!(headers)
      Spree::Collections::AddProducts.call(collections: [collection], products: [product, second_product])
    end

    it 'removes every product from every collection' do
      post :bulk_remove_from_collections, params: {
        ids: [product.prefixed_id, second_product.prefixed_id],
        collection_ids: [collection.prefixed_id]
      }, as: :json

      expect(response).to have_http_status(:ok)
      expect(json_response).to eq('product_count' => 2, 'collection_count' => 1)
      expect(product.reload.collections).not_to include(collection)
      expect(second_product.reload.collections).not_to include(collection)
    end
  end

  describe 'POST #bulk_add_to_categories' do
    let(:category) { Spree::Category.create!(name: 'Category 6') }
    let(:other_category) { Spree::Category.create!(name: 'Category 7') }
    let!(:second_product) { spree_products(:cap) }

    before { request.headers.merge!(headers) }

    it 'attaches every product to every category' do
      post :bulk_add_to_categories, params: {
        ids: [product.prefixed_id, second_product.prefixed_id],
        category_ids: [category.prefixed_id, other_category.prefixed_id]
      }, as: :json

      expect(response).to have_http_status(:ok)
      expect(json_response).to eq('product_count' => 2, 'category_count' => 2)
      expect(product.reload.categories).to include(category, other_category)
      expect(second_product.reload.categories).to include(category, other_category)
    end

    it 'attaches to a taxonomy-less, store-owned category' do
      # Regression: categories were scoped via the through-taxonomy association,
      # which misses store-owned categories that have no taxonomy.
      store_category = Spree::Category.create!(name: 'Store Owned', store: store)

      post :bulk_add_to_categories, params: {
        ids: [product.prefixed_id],
        category_ids: [store_category.prefixed_id]
      }, as: :json

      expect(response).to have_http_status(:ok)
      expect(json_response['category_count']).to eq(1)
      expect(product.reload.categories).to include(store_category)
    end

    it 'silently ignores categories from other stores' do
      foreign_category = Spree::Category.create!(name: 'Category 9', store: spree_stores(:other))

      post :bulk_add_to_categories, params: {
        ids: [product.prefixed_id],
        category_ids: [category.prefixed_id, foreign_category.prefixed_id]
      }, as: :json

      expect(response).to have_http_status(:ok)
      expect(json_response['category_count']).to eq(1)
      expect(product.reload.categories).to include(category)
      expect(product.reload.categories).not_to include(foreign_category)
    end

    it 'silently drops products from other stores' do
      other_store_product = spree_products(:elsewhere)

      post :bulk_add_to_categories, params: {
        ids: [product.prefixed_id, other_store_product.prefixed_id],
        category_ids: [category.prefixed_id]
      }, as: :json

      expect(response).to have_http_status(:ok)
      expect(json_response['product_count']).to eq(1)
      expect(other_store_product.reload.categories).to be_empty
    end

    it 'is idempotent — re-adding existing categories is a no-op' do
      product.categories << category

      expect do
        post :bulk_add_to_categories, params: {
          ids: [product.prefixed_id], category_ids: [category.prefixed_id]
        }, as: :json
      end.not_to change { product.reload.categories.count }

      expect(response).to have_http_status(:ok)
    end

    it 'is a no-op when category_ids is empty' do
      post :bulk_add_to_categories, params: {
        ids: [product.prefixed_id], category_ids: []
      }, as: :json

      expect(response).to have_http_status(:ok)
      expect(json_response).to eq('product_count' => 1, 'category_count' => 0)
      expect(product.reload.categories).to be_empty
    end

    it 'is a no-op when ids is empty' do
      post :bulk_add_to_categories, params: {
        ids: [], category_ids: [category.prefixed_id]
      }, as: :json

      expect(response).to have_http_status(:ok)
      expect(json_response).to eq('product_count' => 0, 'category_count' => 1)
    end

    it 'assigns the product positions on the category list' do
      post :bulk_add_to_categories, params: {
        ids: [product.prefixed_id, second_product.prefixed_id],
        category_ids: [category.prefixed_id]
      }, as: :json

      positions = [
        product.reload.product_categories.find_by(category: category).position,
        second_product.reload.product_categories.find_by(category: category).position
      ]
      expect(positions).to contain_exactly(1, 2)
    end

    it 'touches the products' do
      product_old_updated_at = product.reload.updated_at
      second_product_old_updated_at = second_product.reload.updated_at

      travel(1.second) do
        post :bulk_add_to_categories, params: {
          ids: [product.prefixed_id, second_product.prefixed_id],
          category_ids: [category.prefixed_id]
        }, as: :json
      end

      expect(product.reload.updated_at).to be > product_old_updated_at
      expect(second_product.reload.updated_at).to be > second_product_old_updated_at
    end

    it 'touches the category' do
      category_old_updated_at = category.reload.updated_at

      travel(1.second) do
        post :bulk_add_to_categories, params: {
          ids: [product.prefixed_id],
          category_ids: [category.prefixed_id]
        }, as: :json
      end

      expect(category.reload.updated_at).to be > category_old_updated_at
    end

  end

  describe 'POST #bulk_remove_from_categories' do
    let(:category) { Spree::Category.create!(name: 'Category 10') }
    let(:other_category) { Spree::Category.create!(name: 'Category 11') }
    let!(:second_product) { spree_products(:cap) }

    before do
      request.headers.merge!(headers)
      product.categories << [category, other_category]
      second_product.categories << category
    end

    it 'detaches every product from every category' do
      post :bulk_remove_from_categories, params: {
        ids: [product.prefixed_id, second_product.prefixed_id],
        category_ids: [category.prefixed_id]
      }, as: :json

      expect(response).to have_http_status(:ok)
      expect(json_response).to eq('product_count' => 2, 'category_count' => 1)
      expect(product.reload.categories).not_to include(category)
      expect(product.reload.categories).to include(other_category)
      expect(second_product.reload.categories).not_to include(category)
    end

    it 'is a no-op for products not in the category' do
      stray = spree_products(:belt)

      post :bulk_remove_from_categories, params: {
        ids: [stray.prefixed_id], category_ids: [category.prefixed_id]
      }, as: :json

      expect(response).to have_http_status(:ok)
      expect(stray.reload.categories).to be_empty
    end

    it 'touches the products' do
      product_old_updated_at = product.reload.updated_at
      second_product_old_updated_at = second_product.reload.updated_at

      travel(1.second) do
        post :bulk_remove_from_categories, params: {
          ids: [product.prefixed_id, second_product.prefixed_id],
          category_ids: [category.prefixed_id]
        }, as: :json
      end

      expect(product.reload.updated_at).to be > product_old_updated_at
      expect(second_product.reload.updated_at).to be > second_product_old_updated_at
    end

    it 'touches the categories' do
      category_old_updated_at = category.reload.updated_at
      other_category_old_updated_at = other_category.reload.updated_at

      travel(1.second) do
        post :bulk_remove_from_categories, params: {
          ids: [product.prefixed_id],
          category_ids: [category.prefixed_id, other_category.prefixed_id]
        }, as: :json
      end

      expect(category.reload.updated_at).to be > category_old_updated_at
      expect(other_category.reload.updated_at).to be > other_category_old_updated_at
    end

    # Legacy spec: after products are detached, surviving classifications
    # collapse their `position` values to a contiguous sequence (1, 2, …).
    it 'reassigns the positions of surviving products on the category list' do
      survivor = spree_products(:belt)
      latecomer = spree_products(:scarf)
      survivor.categories << category
      latecomer.categories << category

      post :bulk_remove_from_categories, params: {
        ids: [product.prefixed_id, second_product.prefixed_id],
        category_ids: [category.prefixed_id]
      }, as: :json

      positions = [
        survivor.reload.product_categories.find_by(category: category)&.position,
        latecomer.reload.product_categories.find_by(category: category)&.position
      ].compact.sort

      expect(positions).to eq([1, 2])
    end

  end

  describe 'POST #bulk_add_to_channels' do
    let!(:channel_a) { Spree::Channel.create!(store: store, name: 'Channel A', code: 'channel-a') }
    let!(:channel_b) { Spree::Channel.create!(store: store, name: 'Channel B', code: 'channel-b') }
    let!(:second_product) { spree_products(:cap) }

    before { request.headers.merge!(headers) }

    it 'publishes every product on every channel' do
      post :bulk_add_to_channels, params: {
        ids: [product.prefixed_id, second_product.prefixed_id],
        channel_ids: [channel_a.prefixed_id, channel_b.prefixed_id]
      }, as: :json

      expect(response).to have_http_status(:ok)
      expect(json_response).to eq('product_count' => 2, 'channel_count' => 2)
      expect(channel_a.reload.products).to include(product, second_product)
      expect(channel_b.reload.products).to include(product, second_product)
    end

    it 'silently ignores channels from other stores' do
      foreign_channel = Spree::Channel.create!(name: 'Channel 7', store: spree_stores(:other), code: 'foreign')

      post :bulk_add_to_channels, params: {
        ids: [product.prefixed_id],
        channel_ids: [channel_a.prefixed_id, foreign_channel.prefixed_id]
      }, as: :json

      expect(response).to have_http_status(:ok)
      expect(json_response['channel_count']).to eq(1)
      expect(channel_a.reload.products).to include(product)
      expect(foreign_channel.reload.products).not_to include(product)
    end

    it 'silently drops products from other stores' do
      other_store_product = spree_products(:elsewhere)

      post :bulk_add_to_channels, params: {
        ids: [product.prefixed_id, other_store_product.prefixed_id],
        channel_ids: [channel_a.prefixed_id]
      }, as: :json

      expect(response).to have_http_status(:ok)
      expect(json_response['product_count']).to eq(1)
      expect(channel_a.reload.products).not_to include(other_store_product)
    end

  end

  describe 'POST #bulk_remove_from_channels' do
    let!(:channel_a) { Spree::Channel.create!(store: store, name: 'Channel A', code: 'channel-a') }
    let!(:channel_b) { Spree::Channel.create!(store: store, name: 'Channel B', code: 'channel-b') }
    let!(:second_product) { spree_products(:cap) }

    before do
      request.headers.merge!(headers)
      channel_a.add_products([product.id, second_product.id])
      channel_b.add_products([product.id])
    end

    it 'unpublishes every listed product from every listed channel' do
      post :bulk_remove_from_channels, params: {
        ids: [product.prefixed_id, second_product.prefixed_id],
        channel_ids: [channel_a.prefixed_id]
      }, as: :json

      expect(response).to have_http_status(:ok)
      expect(json_response).to include('product_count' => 2, 'channel_count' => 1, 'removed' => 2)
      expect(channel_a.reload.products).not_to include(product, second_product)
      expect(channel_b.reload.products).to include(product)
    end

    it 'silently ignores channels from other stores' do
      foreign_channel = Spree::Channel.create!(name: 'Channel 10', store: spree_stores(:other), code: 'foreign')
      foreign_channel.add_products([product.id])

      post :bulk_remove_from_channels, params: {
        ids: [product.prefixed_id],
        channel_ids: [channel_a.prefixed_id, foreign_channel.prefixed_id]
      }, as: :json

      expect(response).to have_http_status(:ok)
      expect(json_response['channel_count']).to eq(1)
      expect(foreign_channel.reload.products).to include(product)
    end

  end

  describe 'POST #bulk_add_tags' do
    let!(:second_product) { spree_products(:cap) }

    before { request.headers.merge!(headers) }

    # Tag changes flip automatic-collection matches; after_bulk_tags_change kicks
    # bulk_auto_match_collections, which enqueues one job per live (non-deleted,
    # non-archived) product, and only when the store has automatic collections.
    describe 'auto matching collections' do
      let!(:active_a) { spree_products(:belt).tap { |product| product.update!(status: :active) } }
      let!(:active_b) { spree_products(:scarf).tap { |product| product.update!(status: :active) } }
      let!(:archived) { spree_products(:gloves).tap { |product| product.update!(status: :archived) } }
      let!(:soft_deleted) do
        Spree::Product.create!(
          name: 'Product 3',
          sku: 'PRODUCT-3',
          prices: [{ currency: 'USD', amount: 19.99 }],
          status: :draft,
          deleted_at: Time.current
        )
      end

      let(:bulk_ids) { [active_a, active_b, archived, soft_deleted].map(&:prefixed_id) }

      context 'on a store with automatic collections' do
        let!(:auto_collection) do
          Spree::Collection.create!(
            name: 'Automatic Collection 5',
            automatic: true,
            rules_match_policy: 'all',
            store: store
          )
        end

        before { Spree::CollectionRules::Tag.create!(collection: auto_collection, value: 'summer') }

        it 'auto matches collections in bulk only for live active products' do
          expect do
            post :bulk_add_tags, params: { ids: bulk_ids, tags: ['summer'] }, as: :json
          end.to have_enqueued_job(Spree::Products::AutoMatchCollectionsJob)
            .on_queue(Spree.queues.collections)
            .exactly(:twice)

          jobs = Spree::Products::AutoMatchCollectionsJob.queue_adapter.enqueued_jobs.last(2)
          expect(jobs.map { |job| job['arguments'] }).to contain_exactly(
            [active_a.id, ['tags']], [active_b.id, ['tags']]
          )
        end
      end

      context 'on a store without any automatic collections' do
        it 'skips auto matching collections' do
          expect do
            post :bulk_add_tags, params: { ids: bulk_ids, tags: ['summer'] }, as: :json
          end.not_to have_enqueued_job(Spree::Products::AutoMatchCollectionsJob)
        end
      end
    end

    it 'adds the listed tags to every listed product' do
      post :bulk_add_tags, params: {
        ids: [product.prefixed_id, second_product.prefixed_id],
        tags: %w[summer sale]
      }, as: :json

      expect(response).to have_http_status(:ok)
      expect(json_response).to eq('product_count' => 2, 'tag_count' => 2)
      expect(product.reload.tag_list).to include('summer', 'sale')
      expect(second_product.reload.tag_list).to include('summer', 'sale')
    end

    it 'is idempotent — re-adding the same tag does not duplicate it' do
      product.tag_list.add('summer')
      product.save!

      post :bulk_add_tags, params: {
        ids: [product.prefixed_id], tags: ['summer']
      }, as: :json

      expect(response).to have_http_status(:ok)
      expect(product.reload.tag_list.count { |t| t == 'summer' }).to eq(1)
    end

    it 'strips whitespace from tag names' do
      post :bulk_add_tags, params: {
        ids: [product.prefixed_id], tags: ['  summer  ']
      }, as: :json

      expect(response).to have_http_status(:ok)
      expect(product.reload.tag_list).to include('summer')
      expect(product.reload.tag_list).not_to include('  summer  ')
    end

    it 'silently drops products from other stores' do
      other_store_product = spree_products(:elsewhere)

      post :bulk_add_tags, params: {
        ids: [product.prefixed_id, other_store_product.prefixed_id],
        tags: ['summer']
      }, as: :json

      expect(response).to have_http_status(:ok)
      expect(json_response['product_count']).to eq(1)
      expect(other_store_product.reload.tag_list).to be_empty
    end

    it 'is a no-op when tags is empty' do
      post :bulk_add_tags, params: {
        ids: [product.prefixed_id], tags: []
      }, as: :json

      expect(response).to have_http_status(:ok)
      expect(json_response).to eq('product_count' => 1, 'tag_count' => 0)
      expect(product.reload.tag_list).to be_empty
    end

    it 'is a no-op when ids is empty' do
      post :bulk_add_tags, params: { ids: [], tags: ['summer'] }, as: :json

      expect(response).to have_http_status(:ok)
      expect(json_response).to eq('product_count' => 0, 'tag_count' => 1)
    end

    it 'reindexes products' do
      allow_any_instance_of(Spree::Product).to receive(:search_indexing_enabled?).and_return(true)

      expect do
        post :bulk_add_tags, params: {
          ids: [product.prefixed_id, second_product.prefixed_id],
          tags: ['summer']
        }, as: :json
      end.to have_enqueued_job(Spree::SearchProvider::IndexJob).exactly(2).times
    end
  end

  describe 'POST #bulk_remove_tags' do
    let!(:second_product) { spree_products(:cap) }

    before do
      request.headers.merge!(headers)
      product.tag_list.add('summer', 'sale')
      product.save!
      second_product.tag_list.add('summer')
      second_product.save!
    end

    it 'removes the listed tags from every listed product' do
      post :bulk_remove_tags, params: {
        ids: [product.prefixed_id, second_product.prefixed_id],
        tags: ['summer']
      }, as: :json

      expect(response).to have_http_status(:ok)
      expect(json_response).to eq('product_count' => 2, 'tag_count' => 1)
      expect(product.reload.tag_list).not_to include('summer')
      expect(product.reload.tag_list).to include('sale')
      expect(second_product.reload.tag_list).not_to include('summer')
    end

    it 'is a no-op for products without the tag' do
      stray = spree_products(:belt)

      post :bulk_remove_tags, params: {
        ids: [stray.prefixed_id], tags: ['summer']
      }, as: :json

      expect(response).to have_http_status(:ok)
      expect(stray.reload.tag_list).to be_empty
    end

    it 'is a no-op for tags that don\'t exist' do
      post :bulk_remove_tags, params: {
        ids: [product.prefixed_id], tags: ['nonexistent-tag']
      }, as: :json

      expect(response).to have_http_status(:ok)
      expect(product.reload.tag_list).to include('summer', 'sale')
    end

    it 'reindexes products' do
      allow_any_instance_of(Spree::Product).to receive(:search_indexing_enabled?).and_return(true)

      expect do
        post :bulk_remove_tags, params: {
          ids: [product.prefixed_id, second_product.prefixed_id],
          tags: ['summer']
        }, as: :json
      end.to have_enqueued_job(Spree::SearchProvider::IndexJob).exactly(2).times
    end
  end

  describe 'DELETE #bulk_destroy' do
    let!(:second_product) { spree_products(:cap) }

    before { request.headers.merge!(headers) }

    it 'soft-deletes the listed products' do
      delete :bulk_destroy, params: {
        ids: [product.prefixed_id, second_product.prefixed_id]
      }, as: :json

      expect(response).to have_http_status(:ok)
      expect(json_response).to eq('product_count' => 2)
      expect(product.reload.deleted_at).not_to be_nil
      expect(second_product.reload.deleted_at).not_to be_nil
    end

    it 'silently drops products from other stores' do
      other_store_product = spree_products(:elsewhere)

      delete :bulk_destroy, params: {
        ids: [product.prefixed_id, other_store_product.prefixed_id]
      }, as: :json

      expect(response).to have_http_status(:ok)
      expect(json_response['product_count']).to eq(1)
      expect(other_store_product.reload.deleted_at).to be_nil
    end

    it 'is a no-op when ids is empty' do
      expect do
        delete :bulk_destroy, params: { ids: [] }, as: :json
      end.not_to change(Spree::Product.where(deleted_at: nil), :count)

      expect(response).to have_http_status(:ok)
      expect(json_response).to eq('product_count' => 0)
    end

    it 'rejects an omitted ids param with 422' do
      delete :bulk_destroy, params: {}, as: :json

      expect(response).to have_http_status(:unprocessable_content)
      expect(json_response.dig('error', 'code')).to eq('missing_ids')
    end

    it 'returns 0 when the only IDs reference unreachable products' do
      other_store_product = spree_products(:elsewhere)

      delete :bulk_destroy, params: {
        ids: [other_store_product.prefixed_id]
      }, as: :json

      expect(response).to have_http_status(:ok)
      expect(json_response).to eq('product_count' => 0)
      expect(other_store_product.reload.deleted_at).to be_nil
    end
  end

  describe 'translations matrix on show' do
    before do
      configure_supported_locales(store, %w[en de fr])
      request.headers.merge!(headers)
    end

    it 'returns the matrix only when ?expand=translations is requested' do
      Mobility.with_locale(:de) { product.update!(name: 'Espressomaschine') }

      get :show, params: { id: product.prefixed_id }, as: :json
      expect(json_response).not_to have_key('translations')

      get :show, params: { id: product.prefixed_id, expand: 'translations' }, as: :json
      expect(json_response['translations']['de']['name']).to eq('Espressomaschine')
    end
  end
  describe 'validate hooks' do
    before { request.headers.merge!(headers) }
    after { Spree.hooks.clear! }

    it 'rejects a create with the handler\'s field errors' do
      Spree.hooks.register('products.create.validate') do |flow|
        flow.errors.add(:name, :reserved_word, message: 'may not mention a competitor')
        flow.reject!
      end

      expect do
        post :create, params: { name: 'Better than BrandX' }, as: :json
      end.not_to change(Spree::Product, :count)

      expect(response).to have_http_status(:unprocessable_content)
      # Admin details carry the symbolic code beside the text so the dashboard
      # renders its own copy; the message stays for everyone else.
      # `specific` is false: `reserved_word` is the handler's own code, with no
      # Rails default the message could be overriding, so a client holding a
      # translation for that code should use it.
      expect(json_response['error']['details']['name']).to eq(
        [{ 'code' => 'reserved_word', 'message' => 'may not mention a competitor',
           'specific' => false }]
      )
    end

    it 'rejects an update' do
      product = spree_products(:cap).tap { |product| product.update!(name: 'Original') }
      Spree.hooks.register('products.update.validate') { |flow| flow.reject!('locked for editing') }

      patch :update, params: { id: product.prefixed_id, name: 'Renamed' }, as: :json

      expect(response).to have_http_status(:unprocessable_content)
      expect(product.reload.name).to eq('Original')
    end

    it 'refuses a destroy' do
      product = spree_products(:cap)
      Spree.hooks.register('products.destroy.validate') { |flow| flow.reject!('still under contract') }

      delete :destroy, params: { id: product.prefixed_id }, as: :json

      expect(response).to have_http_status(:unprocessable_content)
      expect(product.reload.deleted_at).to be_nil
    end
  end

  # The documented extension path: declare the attribute on the model, and every
  # v3 endpoint that writes it accepts the attribute. Products is the worked
  # example in the docs AND a controller that builds its allowlist by hand, so
  # it is the regression that matters.
  describe 'extension-contributed attributes' do
    before { request.headers.merge!(headers) }

    around do |example|
      originals = [Spree::Product, Spree::Media, Spree::Variant].index_with(&:additional_permitted_attributes)
      example.run
      originals.each { |model, attributes| model.additional_permitted_attributes = attributes }
    end

    it 'permits an attribute the model declares' do
      # The documented extension contract, exercised for real.
      Spree::Product.additional_permitted_attributes += [:brand_id]

      expect_any_instance_of(described_class).to receive(:permitted_params).at_least(:once).and_wrap_original do |original|
        result = original.call
        expect(result.keys).to include('brand_id')
        result.except('brand_id')
      end

      patch :update, params: { id: product.prefixed_id, brand_id: 'acme' }, as: :json
    end

    it 'permits attributes extensions declare on media and variants inside the nested lists' do
      Spree::Media.additional_permitted_attributes += [:credit]
      Spree::Variant.additional_permitted_attributes += [:brand_code]

      expect_any_instance_of(described_class).to receive(:permitted_params).at_least(:once).and_wrap_original do |original|
        result = original.call
        expect(result[:media].first.keys).to include('credit')
        expect(result[:variants].first.keys).to include('brand_code')
        result.except('media', 'variants')
      end

      patch :update, params: {
        id: product.prefixed_id,
        media: [{ alt: 'Front', credit: 'Jane' }],
        variants: [{ sku: 'EXT-1', brand_code: 'ACME' }]
      }, as: :json
    end

    it 'drops an attribute nobody declared' do
      expect_any_instance_of(described_class).to receive(:permitted_params).at_least(:once).and_wrap_original do |original|
        result = original.call
        expect(result.keys).not_to include('sneaky')
        result
      end

      patch :update, params: { id: product.prefixed_id, sneaky: 'nope' }, as: :json
    end
  end

end
