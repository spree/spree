# frozen_string_literal: true

require 'swagger_helper'

RSpec.describe 'Admin Brands API', type: :request, swagger_doc: 'api-reference/admin.yaml' do
  include_context 'API v3 Admin'

  let!(:brand_record) { create(:brand, store: store, name: 'Bosch') }
  let(:Authorization) { "Bearer #{admin_jwt_token}" }

  path '/api/v3/admin/brands' do
    get 'List brands' do
      tags 'Brands'
      produces 'application/json'
      security [api_key: [], bearer_auth: []]
      description <<~DESC
        The store's brands: who made a product, such as "Bosch" or "Nike". A
        product has at most one, set through its `brand_id`.

        Alphabetical by name unless `sort` says otherwise. Filter with Ransack
        predicates such as `q[name_cont]` or `q[slug_eq]`.
      DESC
      admin_scope :read, :brands

      admin_sdk_example 'brands/list'

      parameter name: 'x-spree-api-key', in: :header, type: :string, required: true
      parameter name: :Authorization, in: :header, type: :string, required: true,
                description: 'Bearer token for admin authentication'
      parameter name: :page, in: :query, type: :integer, required: false, description: 'Page number'
      parameter name: :limit, in: :query, type: :integer, required: false, description: 'Number of records per page'
      parameter name: :sort, in: :query, type: :string, required: false,
                description: 'Sort field (e.g., name, -name, created_at, -created_at). Alphabetical by name when left out.'
      filter_parameters_for

      response '200', 'brands found' do
        let(:'x-spree-api-key') { secret_api_key.plaintext_token }

        before { create(:brand, store: store, name: 'Acme') }

        schema SwaggerSchemaHelpers.paginated('Brand')

        run_test! do |response|
          data = JSON.parse(response.body)
          expect(data['data'].pluck('name')).to eq(%w[Acme Bosch])
        end
      end

      response '401', 'unauthorized' do
        let(:'x-spree-api-key') { 'invalid' }
        let(:Authorization) { 'Bearer invalid' }

        schema '$ref' => '#/components/schemas/ErrorResponse'

        run_test!
      end
    end

    post 'Create a brand' do
      tags 'Brands'
      consumes 'application/json'
      produces 'application/json'
      security [api_key: [], bearer_auth: []]
      description <<~DESC
        Adds a brand to this store. The slug is generated from the name when
        left out, and must be unique within the store.
      DESC
      admin_scope :write, :brands

      admin_sdk_example 'brands/create'

      parameter name: 'x-spree-api-key', in: :header, type: :string, required: true
      parameter name: :Authorization, in: :header, type: :string, required: true,
                description: 'Bearer token for admin authentication'
      request_body_for

      response '201', 'brand created' do
        let(:'x-spree-api-key') { secret_api_key.plaintext_token }
        let(:body) { { name: 'Black & Decker' } }

        schema '$ref' => '#/components/schemas/Brand'

        run_test! do |response|
          data = JSON.parse(response.body)
          expect(data['name']).to eq('Black & Decker')
          expect(data['slug']).to eq('black-and-decker')
        end
      end

      response '422', 'validation error' do
        let(:'x-spree-api-key') { secret_api_key.plaintext_token }
        let(:body) { { name: 'Bosch Tools', slug: 'bosch' } }

        schema '$ref' => '#/components/schemas/ErrorResponse'

        run_test!
      end
    end
  end

  path '/api/v3/admin/brands/{id}' do
    parameter name: :id, in: :path, type: :string, required: true, description: 'Brand ID'

    get 'Get a brand' do
      tags 'Brands'
      produces 'application/json'
      security [api_key: [], bearer_auth: []]
      admin_scope :read, :brands

      admin_sdk_example 'brands/get'

      parameter name: 'x-spree-api-key', in: :header, type: :string, required: true
      parameter name: :Authorization, in: :header, type: :string, required: true,
                description: 'Bearer token for admin authentication'

      response '200', 'brand found' do
        let(:'x-spree-api-key') { secret_api_key.plaintext_token }
        let(:id) { brand_record.prefixed_id }

        schema '$ref' => '#/components/schemas/Brand'

        run_test!
      end

      response '404', 'brand not found' do
        let(:'x-spree-api-key') { secret_api_key.plaintext_token }
        let(:id) { 'brand_nonexistent' }

        schema '$ref' => '#/components/schemas/ErrorResponse'

        run_test!
      end
    end

    patch 'Update a brand' do
      tags 'Brands'
      consumes 'application/json'
      produces 'application/json'
      security [api_key: [], bearer_auth: []]
      description <<~DESC
        Renaming a brand keeps its slug; send `slug` to change it. A changed
        slug is remembered, so the Store API still finds the brand by the old
        one.
      DESC
      admin_scope :write, :brands

      admin_sdk_example 'brands/update'

      parameter name: 'x-spree-api-key', in: :header, type: :string, required: true
      parameter name: :Authorization, in: :header, type: :string, required: true,
                description: 'Bearer token for admin authentication'
      request_body_for

      response '200', 'brand updated' do
        let(:'x-spree-api-key') { secret_api_key.plaintext_token }
        let(:id) { brand_record.prefixed_id }
        let(:body) { { name: 'Robert Bosch' } }

        schema '$ref' => '#/components/schemas/Brand'

        run_test! do |response|
          data = JSON.parse(response.body)
          expect(data['name']).to eq('Robert Bosch')
          expect(data['slug']).to eq('bosch')
        end
      end
    end

    delete 'Delete a brand' do
      tags 'Brands'
      security [api_key: [], bearer_auth: []]
      description <<~DESC
        Deletes the brand. Its products are kept and lose their brand.
      DESC
      admin_scope :write, :brands

      admin_sdk_example 'brands/delete'

      parameter name: 'x-spree-api-key', in: :header, type: :string, required: true
      parameter name: :Authorization, in: :header, type: :string, required: true,
                description: 'Bearer token for admin authentication'

      response '204', 'brand deleted' do
        let(:'x-spree-api-key') { secret_api_key.plaintext_token }
        let(:id) { brand_record.prefixed_id }

        run_test!
      end
    end
  end
end
