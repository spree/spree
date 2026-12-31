# frozen_string_literal: true

require 'swagger_helper'

RSpec.describe 'Categories API', type: :request, swagger_doc: 'api-reference/store.yaml' do
  use_record_fixtures

  include_context 'API v3 Store'
  let!(:root_category) { Spree::Category.create!(name: 'Catalog', store: store, channels: [store.default_channel]) }
  let!(:category) { Spree::Category.create!(name: 'Category 2', parent: root_category, channels: [store.default_channel]) }
  let!(:child_category) { Spree::Category.create!(name: 'Category 3', parent: category, channels: [store.default_channel]) }
  let!(:product) { spree_products(:shirt).tap { |product| product.update!(status: 'active', categories: [category]) } }
  let!(:other_store) { spree_stores(:other) }
  let!(:other_category) { Spree::Category.create!(name: 'Category 4', store: other_store, channels: [other_store.default_channel]) }

  path '/api/v3/store/categories' do
    get 'List categories' do
      tags 'Product Catalog'
      produces 'application/json'
      security [api_key: []]
      description 'Returns a paginated list of categories for the current store'

      sdk_example 'categories/list'

      parameter name: 'x-spree-api-key', in: :header, type: :string, required: true
      buying_company_parameter
      parameter name: :page, in: :query, type: :integer, required: false
      parameter name: :limit, in: :query, type: :integer, required: false
      filter_parameters_for
      parameter name: :fields, in: :query, type: :string, required: false,
                description: 'Comma-separated list of fields to include (e.g., name,slug,price). id is always included.'

      response '200', 'categories found' do
        let(:'x-spree-api-key') { api_key.token }

        schema type: :object,
               properties: {
                 data: { type: :array, items: { '$ref' => '#/components/schemas/Category' } },
                 meta: { '$ref' => '#/components/schemas/PaginationMeta' }
               }

        run_test! do |response|
          data = JSON.parse(response.body)
          expect(data['data']).to be_an(Array)
          expect(data['data'].size).to be >= 1
          # Should not include categories from other stores
          ids = data['data'].map { |t| t['id'] }
          expect(ids).not_to include(other_category.prefixed_id)
        end
      end

      response '401', 'unauthorized' do
        let(:'x-spree-api-key') { 'invalid' }

        schema '$ref' => '#/components/schemas/ErrorResponse'

        run_test!
      end
    end
  end

  path '/api/v3/store/categories/{id}' do
    get 'Get a category' do
      tags 'Product Catalog'
      produces 'application/json'
      security [api_key: []]
      description 'Returns a single category by permalink or prefix ID'

      sdk_example 'categories/get'

      parameter name: 'x-spree-api-key', in: :header, type: :string, required: true
      buying_company_parameter
      parameter name: :id, in: :path, type: :string, required: true,
                description: 'Category permalink (e.g., clothing/shirts) or prefix ID (e.g., ctg_abc123)'
      parameter name: :expand, in: :query, type: :string, required: false,
                description: 'Expand associations (children, parent, ancestors, custom_fields)'
      parameter name: :fields, in: :query, type: :string, required: false,
                description: 'Comma-separated list of fields to include (e.g., name,slug,price). id is always included.'

      response '200', 'category found by permalink' do
        let(:'x-spree-api-key') { api_key.token }
        let(:id) { category.permalink }

        schema '$ref' => '#/components/schemas/Category'

        run_test! do |response|
          data = JSON.parse(response.body)
          expect(data['name']).to eq(category.name)
        end
      end

      response '200', 'category found by prefix ID' do
        let(:'x-spree-api-key') { api_key.token }
        let(:id) { category.to_param }

        schema '$ref' => '#/components/schemas/Category'

        run_test! do |response|
          data = JSON.parse(response.body)
          expect(data['name']).to eq(category.name)
        end
      end

      response '404', 'category not found' do
        let(:'x-spree-api-key') { api_key.token }
        let(:id) { 'non-existent-permalink' }

        schema '$ref' => '#/components/schemas/ErrorResponse'

        run_test!
      end

      response '404', 'category from other store not accessible' do
        let(:'x-spree-api-key') { api_key.token }
        let(:id) { other_category.permalink }

        schema '$ref' => '#/components/schemas/ErrorResponse'

        run_test!
      end

      response '401', 'unauthorized' do
        let(:'x-spree-api-key') { 'invalid' }
        let(:id) { category.permalink }

        schema '$ref' => '#/components/schemas/ErrorResponse'

        run_test!
      end
    end
  end

end
