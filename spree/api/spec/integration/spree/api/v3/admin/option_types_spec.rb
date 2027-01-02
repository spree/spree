# frozen_string_literal: true

require 'swagger_helper'

RSpec.describe 'Admin Option Types API', type: :request, swagger_doc: 'api-reference/admin.yaml' do
  include_context 'API v3 Admin'

  let!(:option_type) { Spree::OptionType.create!(name: 'option-type-1', label: 'Option Type 1') }
  let(:Authorization) { "Bearer #{admin_jwt_token}" }

  path '/api/v3/admin/option_types' do
    get 'List option types' do
      tags 'Option Types'
      produces 'application/json'
      security [api_key: [], bearer_auth: []]
      description 'Returns a paginated list of option types.'
      admin_scope :read, :products

      admin_sdk_example 'option-types/list'

      parameter name: 'x-spree-api-key', in: :header, type: :string, required: true
      parameter name: :Authorization, in: :header, type: :string, required: true,
                description: 'Bearer token for admin authentication'
      parameter name: :page, in: :query, type: :integer, required: false, description: 'Page number'
      parameter name: :limit, in: :query, type: :integer, required: false, description: 'Number of records per page'
      filter_parameters_for
      parameter name: :expand, in: :query, type: :string, required: false,
                description: 'Comma-separated associations to expand (e.g., option_values). Use dot notation for nested expand (max 4 levels).'
      parameter name: :fields, in: :query, type: :string, required: false,
                description: 'Comma-separated list of fields to include (e.g., name,label,position). id is always included.'

      response '200', 'option types found' do
        let(:'x-spree-api-key') { secret_api_key.plaintext_token }

        schema SwaggerSchemaHelpers.paginated('OptionType')

        run_test! do |response|
          data = JSON.parse(response.body)
          expect(data['data']).to be_an(Array)
          expect(data['data'].length).to be >= 1
        end
      end

      response '401', 'unauthorized' do
        let(:'x-spree-api-key') { 'invalid' }
        let(:Authorization) { 'Bearer invalid' }

        schema '$ref' => '#/components/schemas/ErrorResponse'

        run_test!
      end
    end

    post 'Create an option type' do
      tags 'Option Types'
      consumes 'application/json'
      produces 'application/json'
      security [api_key: [], bearer_auth: []]
      description <<~DESC
        Creates a new option type. Supports nested option values.

        Option values can be provided inline and will be created or updated by name.
      DESC
      admin_scope :write, :products

      admin_sdk_example 'option-types/create'

      parameter name: 'x-spree-api-key', in: :header, type: :string, required: true
      parameter name: :Authorization, in: :header, type: :string, required: true,
                description: 'Bearer token for admin authentication'
      request_body_for

      response '201', 'option type created' do
        let(:'x-spree-api-key') { secret_api_key.plaintext_token }
        let(:body) { { name: 'material', label: 'Material' } }

        schema '$ref' => '#/components/schemas/OptionType'

        run_test! do |response|
          data = JSON.parse(response.body)
          expect(data['name']).to eq('material')
          expect(data['label']).to eq('Material')
        end
      end

      response '422', 'validation error' do
        let(:'x-spree-api-key') { secret_api_key.plaintext_token }
        let(:body) { { name: '', label: '' } }

        schema '$ref' => '#/components/schemas/ErrorResponse'

        run_test!
      end
    end
  end

  path '/api/v3/admin/option_types/{option_type_id}/option_values' do
    post 'Add an option value' do
      tags 'Option Types'
      consumes 'application/json'
      produces 'application/json'
      security [api_key: [], bearer_auth: []]
      description <<~DESC
        Adds one value to an option type without sending the whole list.
        Updating an option type replaces its values, so a list loaded earlier
        would drop values added since, such as the ones sellers add when the
        store's `seller_option_additions` allows it. Use this to add a value.

        A value whose name already exists is returned with 200, unchanged; a
        new one answers 201.
      DESC
      admin_scope :write, :products

      admin_sdk_example 'option-types/option-values/create'

      parameter name: 'x-spree-api-key', in: :header, type: :string, required: true
      parameter name: :Authorization, in: :header, type: :string, required: true,
                description: 'Bearer token for admin authentication'
      parameter name: :option_type_id, in: :path, type: :string, required: true, description: 'Option type ID'
      request_body_for

      let(:option_type_id) { option_type.prefixed_id }

      response '201', 'option value added' do
        let(:'x-spree-api-key') { secret_api_key.plaintext_token }
        let(:body) { { label: 'Navy blue', color_code: '#000080' } }

        schema '$ref' => '#/components/schemas/OptionValue'

        run_test! do |response|
          expect(JSON.parse(response.body)['name']).to eq('navy-blue')
        end
      end

      response '422', 'validation error' do
        let(:'x-spree-api-key') { secret_api_key.plaintext_token }
        let(:body) { { label: 'Navy blue', color_code: 'navy' } }

        schema '$ref' => '#/components/schemas/ErrorResponse'

        run_test!
      end
    end
  end

  path '/api/v3/admin/option_types/{id}' do
    get 'Get an option type' do
      tags 'Option Types'
      produces 'application/json'
      security [api_key: [], bearer_auth: []]
      description 'Returns a single option type by ID, including its option values.'
      admin_scope :read, :products

      admin_sdk_example 'option-types/get'

      parameter name: 'x-spree-api-key', in: :header, type: :string, required: true
      parameter name: :Authorization, in: :header, type: :string, required: true,
                description: 'Bearer token for admin authentication'
      parameter name: :id, in: :path, type: :string, required: true, description: 'Option type ID'
      parameter name: :expand, in: :query, type: :string, required: false,
                description: 'Comma-separated associations to expand (e.g., option_values). Use dot notation for nested expand (max 4 levels).'
      parameter name: :fields, in: :query, type: :string, required: false,
                description: 'Comma-separated list of fields to include (e.g., name,label,position). id is always included.'

      response '200', 'option type found' do
        let(:'x-spree-api-key') { secret_api_key.plaintext_token }
        let(:id) { option_type.prefixed_id }

        schema '$ref' => '#/components/schemas/OptionType'

        run_test! do |response|
          data = JSON.parse(response.body)
          expect(data['id']).to eq(option_type.prefixed_id)
        end
      end

      response '404', 'option type not found' do
        let(:'x-spree-api-key') { secret_api_key.plaintext_token }
        let(:id) { 'ot_nonexistent' }

        schema '$ref' => '#/components/schemas/ErrorResponse'

        run_test!
      end
    end

    patch 'Update an option type' do
      tags 'Option Types'
      consumes 'application/json'
      produces 'application/json'
      security [api_key: [], bearer_auth: []]
      description 'Updates an option type. Supports updating nested option values.'
      admin_scope :write, :products

      admin_sdk_example 'option-types/update'

      parameter name: 'x-spree-api-key', in: :header, type: :string, required: true
      parameter name: :Authorization, in: :header, type: :string, required: true,
                description: 'Bearer token for admin authentication'
      parameter name: :id, in: :path, type: :string, required: true, description: 'Option type ID'
      request_body_for

      response '200', 'option type updated' do
        let(:'x-spree-api-key') { secret_api_key.plaintext_token }
        let(:id) { option_type.prefixed_id }
        let(:body) { { label: 'Updated Label' } }

        schema '$ref' => '#/components/schemas/OptionType'

        run_test! do |response|
          data = JSON.parse(response.body)
          expect(data['label']).to eq('Updated Label')
        end
      end

      response '422', 'validation error' do
        let(:'x-spree-api-key') { secret_api_key.plaintext_token }
        let(:id) { option_type.prefixed_id }
        let(:body) { { label: '' } }

        schema '$ref' => '#/components/schemas/ErrorResponse'

        run_test!
      end
    end

    delete 'Delete an option type' do
      tags 'Option Types'
      security [api_key: [], bearer_auth: []]
      description 'Deletes an option type.'
      admin_scope :write, :products

      admin_sdk_example 'option-types/delete'

      parameter name: 'x-spree-api-key', in: :header, type: :string, required: true
      parameter name: :Authorization, in: :header, type: :string, required: true,
                description: 'Bearer token for admin authentication'
      parameter name: :id, in: :path, type: :string, required: true, description: 'Option type ID'

      response '204', 'option type deleted' do
        let(:'x-spree-api-key') { secret_api_key.plaintext_token }
        let(:id) { option_type.prefixed_id }

        run_test!
      end
    end
  end
end
