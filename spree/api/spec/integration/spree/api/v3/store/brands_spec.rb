# frozen_string_literal: true

require 'swagger_helper'

RSpec.describe 'Brands API', type: :request, swagger_doc: 'api-reference/store.yaml' do
  include_context 'API v3 Store'

  let!(:brand) { create(:brand, store: store, name: 'Bosch') }

  path '/api/v3/store/brands' do
    get 'List brands' do
      tags 'Product Catalog'
      produces 'application/json'
      security [api_key: []]
      description <<~DESC
        Returns the store's brands, alphabetical by name unless `sort` says
        otherwise. Filter a product list by brand with `q[brand_id_eq]` or
        `q[brand_id_in][]` on the products endpoint.
      DESC

      parameter name: 'x-spree-api-key', in: :header, type: :string, required: true
      parameter name: :page, in: :query, type: :integer, required: false
      parameter name: :limit, in: :query, type: :integer, required: false
      parameter name: :sort, in: :query, type: :string, required: false,
                description: 'Sort order. Prefix with - for descending (e.g., name, -name).'
      filter_parameters_for
      parameter name: :expand, in: :query, type: :string, required: false,
                description: 'Comma-separated associations to expand (`custom_fields`, which returns only fields marked storefront visible).'
      parameter name: :fields, in: :query, type: :string, required: false,
                description: 'Comma-separated list of fields to include. id is always included.'

      response '200', 'brands found' do
        let(:'x-spree-api-key') { api_key.token }

        before do
          create(:brand, store: store, name: 'Acme')
          create(:brand, store: create(:store), name: 'Elsewhere')
        end

        schema type: :object,
               properties: {
                 data: { type: :array, items: { '$ref' => '#/components/schemas/Brand' } },
                 meta: { '$ref' => '#/components/schemas/PaginationMeta' }
               },
               required: %w[data meta]

        run_test! do |response|
          data = JSON.parse(response.body)
          expect(data['data'].pluck('name')).to eq(%w[Acme Bosch])
        end
      end

      response '401', 'unauthorized' do
        let(:'x-spree-api-key') { 'invalid' }

        schema '$ref' => '#/components/schemas/ErrorResponse'

        run_test!
      end
    end
  end

  path '/api/v3/store/brands/{id}' do
    get 'Get a brand' do
      tags 'Product Catalog'
      produces 'application/json'
      security [api_key: []]
      description <<~DESC
        Returns a single brand by slug or prefixed ID, so a storefront can
        route `/brands/bosch` without holding an id. A slug the brand used
        before still finds it; the response carries the current one.
      DESC

      parameter name: 'x-spree-api-key', in: :header, type: :string, required: true
      parameter name: :id, in: :path, type: :string, required: true,
                description: 'Brand slug (e.g., bosch) or prefixed ID (e.g., brand_abc123)'
      parameter name: :expand, in: :query, type: :string, required: false,
                description: 'Comma-separated associations to expand (`custom_fields`, which returns only fields marked storefront visible).'
      parameter name: :fields, in: :query, type: :string, required: false,
                description: 'Comma-separated list of fields to include. id is always included.'

      response '200', 'brand found by slug' do
        let(:'x-spree-api-key') { api_key.token }
        let(:id) { 'bosch' }

        schema '$ref' => '#/components/schemas/Brand'

        run_test! do |response|
          data = JSON.parse(response.body)
          expect(data['id']).to eq(brand.prefixed_id)
          expect(data['name']).to eq('Bosch')
          expect(data).not_to have_key('metadata')
        end
      end

      response '404', 'brand not found' do
        let(:'x-spree-api-key') { api_key.token }
        let(:id) { 'no-such-brand' }

        schema '$ref' => '#/components/schemas/ErrorResponse'

        run_test!
      end
    end
  end
end
