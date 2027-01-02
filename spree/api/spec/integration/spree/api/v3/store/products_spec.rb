# frozen_string_literal: true

require 'swagger_helper'

RSpec.describe 'Products API', type: :request, swagger_doc: 'api-reference/store.yaml' do
  use_record_fixtures

  include_context 'API v3 Store'

  let(:category) { Spree::Category.create!(name: 'Clothing', channels: [store.default_channel]) }
  let(:child_category) { Spree::Category.create!(parent: category, name: 'Shirts', channels: [store.default_channel]) }

  let(:option_type) { Spree::OptionType.create!(name: 'size', label: 'Size', filterable: true) }
  let(:option_value_small) { Spree::OptionValue.create!(option_type: option_type, name: 'small', label: 'S') }

  let!(:product) do
    spree_products(:shirt).tap do |product|
      product.update!(status: 'active', categories: [child_category], description: '<p>A <strong>comfortable</strong> cotton t-shirt.</p>')
      product.option_types << option_type
      create_variant(sku: 'SKU-1', product: product, option_values: [option_value_small])
    end
  end
  let!(:product2) { spree_products(:cap).tap { |product| product.update!(status: 'active', categories: [child_category]) } }
  let!(:draft_product) { spree_products(:belt).tap { |product| product.update!(status: 'draft') } }
  let!(:other_store) { spree_stores(:other) }
  let!(:other_store_product) { spree_products(:elsewhere) }

  before { Spree::Product.where.not(id: [product, product2, draft_product, other_store_product].map(&:id)).delete_all }

  path '/api/v3/store/products' do
    get 'List products' do
      tags 'Product Catalog'
      produces 'application/json'
      security [api_key: []]
      description 'Returns a paginated list of active products for the current store'

      sdk_example 'products/list'

      parameter name: 'x-spree-api-key', in: :header, type: :string, required: true,
                description: 'Publishable API key'
      buying_company_parameter
      parameter name: :page, in: :query, type: :integer, required: false,
                description: 'Page number (default: 1)'
      parameter name: :limit, in: :query, type: :integer, required: false,
                description: 'Number of items per page (default: 25, max: 100)'
      parameter name: :sort, in: :query, type: :string, required: false,
                description: 'Sort order. Prefix with - for descending. Values: price, -price, best_selling, name, -name, -available_on, available_on'
      parameter name: 'ids[]', in: :query, required: false,
                schema: { type: :array, items: { type: :string }, maxItems: 100 },
                description: 'Read up to 100 products at once, each by product ID, variant ID (finds its product) or ' \
                             'slug, as Get a product takes them. Products come back in the order asked, each once; an ' \
                             'ID that matches nothing is left out. `meta.ids` maps each ID that matched to its ' \
                             "product's ID. With `ids`, search, filters, sort and paging do not apply. More than 100 " \
                             'is refused with `parameter_invalid`.'
      filter_parameters_for scopes: {
        in_category: "A category's prefixed ID; includes products in its descendants.",
        in_categories: 'Category prefixed IDs; matches products in any of them, including descendants.',
        in_collection: "A collection's prefixed ID.",
        with_option_value_ids: 'Option value IDs (`optval_…`); matches products with any of them.',
        price_gte: 'Lowest price, in the current currency.',
        price_lte: 'Highest price, in the current currency.',
        price_between: 'Lowest and highest price, in the current currency.',
        in_stock: 'Set to `true` for products available to buy.',
        out_of_stock: 'Set to `true` for products that are sold out.'
      }
      parameter name: :expand, in: :query, type: :string, required: false,
                description: 'Comma-separated associations to expand (variants, media, categories, ' \
                             'option_types, seller, seller.policies, variants.price_breaks)'
      parameter name: :fields, in: :query, type: :string, required: false,
                description: 'Comma-separated list of fields to include (e.g., name,slug,price). id is always included.'

      response '200', 'products found' do
        let(:'x-spree-api-key') { api_key.token }

        schema type: :object,
               properties: {
                 data: { type: :array, items: { '$ref' => '#/components/schemas/Product' } },
                 meta: { '$ref' => '#/components/schemas/PaginationMeta' }
               },
               required: %w[data meta]

        run_test! do |response|
          data = JSON.parse(response.body)
          expect(data['data'].size).to eq(2)
          expect(data['meta']).to include('page', 'limit', 'count', 'pages')
        end
      end

      response '401', 'unauthorized - invalid or missing API key' do
        let(:'x-spree-api-key') { 'invalid' }

        schema '$ref' => '#/components/schemas/ErrorResponse'

        run_test! do |response|
          data = JSON.parse(response.body)
          expect(data['error']['code']).to eq('invalid_token')
        end
      end
    end
  end

  path '/api/v3/store/products/{id}' do
    get 'Get a product' do
      tags 'Product Catalog'
      produces 'application/json'
      security [api_key: []]
      description 'Returns a single product by slug or prefix ID'

      sdk_example 'products/get'

      parameter name: 'x-spree-api-key', in: :header, type: :string, required: true,
                description: 'Publishable API key'
      buying_company_parameter
      parameter name: :id, in: :path, type: :string, required: true,
                description: 'Product slug (e.g., spree-tote) or prefix ID (e.g., product_abc123)'
      parameter name: :expand, in: :query, type: :string, required: false,
                description: 'Comma-separated associations to expand (variants, media, categories, ' \
                             'option_types, prior_price, seller, seller.policies). On a marketplace, ' \
                             '`seller` embeds the seller public profile and `seller.policies` adds ' \
                             'their published legal documents; `seller_id` is present without either. ' \
                             '`variants.price_breaks` and `default_variant.price_breaks` add what a buyer pays for ' \
                             'larger quantities. They are `null` unless a signed-in customer buys for an active company, ' \
                             'the one named in `X-Spree-Company` or their only one, and empty when there are none to show.'
      parameter name: :fields, in: :query, type: :string, required: false,
                description: 'Comma-separated list of fields to include (e.g., name,slug,price). id is always included.'

      response '200', 'product found by slug' do
        let(:'x-spree-api-key') { api_key.token }
        let(:id) { product.slug }

        schema '$ref' => '#/components/schemas/Product'

        run_test! do |response|
          data = JSON.parse(response.body)
          expect(data['id']).to eq(product.prefixed_id)
          expect(data['name']).to eq(product.name)
          expect(data['slug']).to eq(product.slug)
          expect(data['description']).to eq('A comfortable cotton t-shirt.')
          expect(data['description_html']).to eq('<p>A <strong>comfortable</strong> cotton t-shirt.</p>')
        end
      end

      response '200', 'product found by prefix ID' do
        let(:'x-spree-api-key') { api_key.token }
        let(:id) { product.to_param }

        schema '$ref' => '#/components/schemas/Product'

        run_test! do |response|
          data = JSON.parse(response.body)
          expect(data['id']).to eq(product.prefixed_id)
        end
      end

      response '404', 'product not found' do
        let(:'x-spree-api-key') { api_key.token }
        let(:id) { 'nonexistent-product' }

        schema '$ref' => '#/components/schemas/ErrorResponse'

        run_test! do |response|
          data = JSON.parse(response.body)
          expect(data['error']['code']).to eq('record_not_found')
        end
      end

      response '404', 'product from another store' do
        let(:'x-spree-api-key') { api_key.token }
        let(:id) { other_store_product.slug }

        schema '$ref' => '#/components/schemas/ErrorResponse'

        run_test!
      end

      response '200', 'product with prior_price expanded' do
        let(:'x-spree-api-key') { api_key.token }
        let(:id) { product.slug }
        let(:expand) { 'prior_price' }

        before do
          # Set up price history on all variant prices to ensure the
          # default_variant's price has history regardless of which variant is selected
          product.variants.each do |v|
            v.prices.base_prices.each do |price|
              price.price_histories.delete_all
              Spree::PriceHistory.create!(
                price: price,
                variant: v,
                amount: 25.0,
                currency: price.currency,
                recorded_at: 1.day.ago
              )
              Spree::PriceHistory.create!(
                price: price,
                variant: v,
                amount: 9.99,
                currency: price.currency,
                recorded_at: 15.days.ago
              )
            end
          end
        end

        run_test! do |response|
          data = JSON.parse(response.body)
          lowest = data['prior_price']
          expect(lowest).to be_present
          expect(lowest['amount']).to eq('9.99')
          expect(lowest['currency']).to eq('USD')
          expect(lowest['display_amount']).to be_present
          expect(lowest['amount_in_cents']).to eq(999)
          expect(lowest['recorded_at']).to be_present
        end
      end

      response '200', 'product without prior_price expanded does not include field' do
        let(:'x-spree-api-key') { api_key.token }
        let(:id) { product.slug }

        run_test! do |response|
          data = JSON.parse(response.body)
          expect(data).not_to have_key('prior_price')
        end
      end

      response '404', 'draft product not visible' do
        let(:'x-spree-api-key') { api_key.token }
        let(:id) { draft_product.slug }

        schema '$ref' => '#/components/schemas/ErrorResponse'

        run_test!
      end
    end
  end

  path '/api/v3/store/products/filters' do
    get 'Get product filters' do
      tags 'Product Catalog'
      produces 'application/json'
      security [api_key: []]
      description <<~DESC
        Returns available filters for products with their options and counts.
        Use this endpoint to build filter UIs for product listing pages.

        The filters are context-aware - when a category_id is provided, only filters
        relevant to products in that category are returned.
      DESC

      sdk_example 'products/filters'

      parameter name: 'x-spree-api-key', in: :header, type: :string, required: true,
                description: 'Publishable API key'
      buying_company_parameter
      parameter name: :category_id, in: :query, type: :string, required: false,
                description: 'Scope filters to products in this category (prefix ID)'
      filter_parameters_for Spree::Api::V3::Store::ProductsController

      response '200', 'filters retrieved successfully' do
        let(:'x-spree-api-key') { api_key.token }

        schema type: :object,
               properties: {
                 filters: {
                   type: :array,
                   description: 'Available filters (price_range, availability, option, category)',
                   items: { type: :object }
                 },
                 sort_options: {
                   type: :array,
                   description: 'Available sort options',
                   items: {
                     type: :object,
                     properties: {
                       id: { type: :string }
                     },
                     required: %w[id]
                   }
                 },
                 default_sort: {
                   type: :string,
                   description: 'Default sort option ID'
                 },
                 total_count: {
                   type: :integer,
                   description: 'Total products matching current filters'
                 }
               },
               required: %w[filters sort_options default_sort total_count]

        run_test! do |response|
          data = JSON.parse(response.body)
          expect(data).to have_key('filters')
          expect(data).to have_key('sort_options')
          expect(data).to have_key('default_sort')
          expect(data).to have_key('total_count')
          expect(data['total_count']).to eq(2)

          # Check price filter
          price_filter = data['filters'].find { |f| f['type'] == 'price_range' }
          expect(price_filter).to be_present
          expect(price_filter).to include('min', 'max', 'currency')

          # Check availability filter
          availability_filter = data['filters'].find { |f| f['type'] == 'availability' }
          expect(availability_filter).to be_present

          # Check option filter
          size_filter = data['filters'].find { |f| f['name'] == 'size' }
          expect(size_filter).to be_present
          expect(size_filter['type']).to eq('option')

          # Check sort options
          sort_ids = data['sort_options'].map { |s| s['id'] }
          expect(sort_ids).to include('manual', 'price', '-available_on')
        end
      end

      response '200', 'filters scoped to category' do
        let(:'x-spree-api-key') { api_key.token }
        let(:category_id) { category.prefixed_id }

        schema type: :object,
               properties: {
                 filters: { type: :array, items: { type: :object } },
                 sort_options: { type: :array, items: { type: :object } },
                 default_sort: { type: :string },
                 total_count: { type: :integer }
               },
               required: %w[filters sort_options default_sort total_count]

        run_test! do |response|
          data = JSON.parse(response.body)

          # Should include category filter with child categories
          category_filter = data['filters'].find { |f| f['type'] == 'category' }
          expect(category_filter).to be_present
          expect(category_filter['options'].map { |t| t['name'] }).to include('Shirts')
        end
      end

      response '401', 'unauthorized - invalid or missing API key' do
        let(:'x-spree-api-key') { 'invalid' }

        schema '$ref' => '#/components/schemas/ErrorResponse'

        run_test! do |response|
          data = JSON.parse(response.body)
          expect(data['error']['code']).to eq('invalid_token')
        end
      end
    end
  end
end
