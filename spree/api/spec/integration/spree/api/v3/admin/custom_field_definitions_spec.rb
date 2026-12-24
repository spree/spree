# frozen_string_literal: true

require 'swagger_helper'

RSpec.describe 'Admin Custom Field Definitions API', type: :request, swagger_doc: 'api-reference/admin.yaml' do
  include_context 'API v3 Admin'

  let!(:product_definition) do
    Spree::CustomFieldDefinition.create!(
      resource_type: 'Spree::Product',
      storefront_visible: true,
      field_type: 'Spree::CustomFields::ShortText',
      label: 'Title',
      namespace: 'specs',
      key: 'fabric'
    )
  end
  let!(:order_definition) do
    Spree::CustomFieldDefinition.create!(
      namespace: 'custom',
      field_type: 'Spree::CustomFields::ShortText',
      storefront_visible: true,
      resource_type: 'Spree::Order',
      key: 'order_notes',
      label: 'Order Notes'
    )
  end
  let(:Authorization) { "Bearer #{admin_jwt_token}" }

  path '/api/v3/admin/custom_field_definitions' do
    get 'List custom field definitions' do
      tags 'Custom Fields'
      produces 'application/json'
      security [api_key: [], bearer_auth: []]
      description 'Returns all defined custom fields. Filter by `?q[resource_type_eq]=product` to narrow to one parent type.'
      admin_scope :read, :settings

      admin_sdk_example 'custom-field-definitions/list'

      parameter name: 'x-spree-api-key', in: :header, type: :string, required: true
      parameter name: :Authorization, in: :header, type: :string, required: true
      parameter name: :expand, in: :query, type: :string, required: false,
                description: 'Comma-separated associations to expand. Use dot notation for nested expand (max 4 levels).'
      parameter name: :fields, in: :query, type: :string, required: false,
                description: 'Comma-separated list of fields to include (e.g., key,label,field_type). id is always included.'
      filter_parameters_for

      response '200', 'definitions returned' do
        let(:'x-spree-api-key') { secret_api_key.plaintext_token }

        run_test! do |response|
          data = JSON.parse(response.body)
          expect(data['data']).to be_an(Array)
          expect(data['data'].length).to be >= 2
          item = data['data'].find { |d| d['key'] == 'fabric' }
          expect(item['namespace']).to eq('specs')
          expect(item['field_type']).to eq('short_text')
          expect(item['storefront_visible']).to eq(true)
          expect(item['resource_type']).to eq('product')
          expect(item['filter_key']).to eq('cf_specs_fabric')
        end
      end
    end

    post 'Create a custom field definition' do
      tags 'Custom Fields'
      consumes 'application/json'
      produces 'application/json'
      security [api_key: [], bearer_auth: []]
      admin_scope :write, :settings

      admin_sdk_example 'custom-field-definitions/create'

      parameter name: 'x-spree-api-key', in: :header, type: :string, required: true
      parameter name: :Authorization, in: :header, type: :string, required: true
      request_body_for

      response '201', 'definition created' do
        let(:'x-spree-api-key') { secret_api_key.plaintext_token }
        let(:body) do
          {
            namespace: 'specs',
            key: 'origin',
            label: 'Country of Origin',
            field_type: 'short_text',
            resource_type: 'product',
            storefront_visible: true
          }
        end

        run_test! do |response|
          data = JSON.parse(response.body)
          expect(data['key']).to eq('origin')
          expect(data['label']).to eq('Country of Origin')
          expect(data['field_type']).to eq('short_text')
          expect(data['storefront_visible']).to eq(true)
        end
      end

      response '201', 'choice definition created with validation rules' do
        let(:'x-spree-api-key') { secret_api_key.plaintext_token }
        let(:body) do
          {
            namespace: 'warehouse',
            key: 'zone',
            label: 'Warehouse zone',
            field_type: 'choice',
            resource_type: 'product',
            validations: {
              required: true,
              choices: [{ value: 'a', label: 'Zone A' }, { value: 'b', label: 'Zone B' }]
            }
          }
        end

        run_test! do |response|
          data = JSON.parse(response.body)
          expect(data['storefront_visible']).to eq(false)
          expect(data['validations']['required']).to eq(true)
          expect(data['validations']['choices'].pluck('value')).to eq(%w[a b])
        end
      end
    end
  end

  path '/api/v3/admin/custom_field_definitions/{id}' do
    let(:id) { product_definition.prefixed_id }

    get 'Show a custom field definition' do
      tags 'Custom Fields'
      produces 'application/json'
      security [api_key: [], bearer_auth: []]
      admin_scope :read, :settings

      admin_sdk_example 'custom-field-definitions/get'

      parameter name: 'x-spree-api-key', in: :header, type: :string, required: true
      parameter name: :Authorization, in: :header, type: :string, required: true
      parameter name: :id, in: :path, type: :string, required: true
      parameter name: :expand, in: :query, type: :string, required: false,
                description: 'Comma-separated associations to expand. Use dot notation for nested expand (max 4 levels).'
      parameter name: :fields, in: :query, type: :string, required: false,
                description: 'Comma-separated list of fields to include (e.g., key,label,field_type). id is always included.'

      response '200', 'definition found' do
        let(:'x-spree-api-key') { secret_api_key.plaintext_token }

        run_test! do |response|
          data = JSON.parse(response.body)
          expect(data['id']).to eq(product_definition.prefixed_id)
          expect(data['key']).to eq('fabric')
        end
      end
    end

    patch 'Update a custom field definition' do
      tags 'Custom Fields'
      consumes 'application/json'
      produces 'application/json'
      security [api_key: [], bearer_auth: []]
      admin_scope :write, :settings

      admin_sdk_example 'custom-field-definitions/update'

      parameter name: 'x-spree-api-key', in: :header, type: :string, required: true
      parameter name: :Authorization, in: :header, type: :string, required: true
      parameter name: :id, in: :path, type: :string, required: true
      request_body_for

      response '200', 'definition updated' do
        let(:'x-spree-api-key') { secret_api_key.plaintext_token }
        let(:body) { { label: 'Fabric Composition', storefront_visible: false } }

        run_test! do |response|
          data = JSON.parse(response.body)
          expect(data['label']).to eq('Fabric Composition')
          expect(data['storefront_visible']).to eq(false)
        end
      end

      response '422', 'field type cannot change' do
        let(:'x-spree-api-key') { secret_api_key.plaintext_token }
        let(:body) { { field_type: 'number' } }

        run_test!
      end
    end

    delete 'Delete a custom field definition' do
      tags 'Custom Fields'
      security [api_key: [], bearer_auth: []]
      description 'Deletes the definition and cascades to all custom field values referencing it.'
      admin_scope :write, :settings

      admin_sdk_example 'custom-field-definitions/delete'

      parameter name: 'x-spree-api-key', in: :header, type: :string, required: true
      parameter name: :Authorization, in: :header, type: :string, required: true
      parameter name: :id, in: :path, type: :string, required: true

      response '204', 'definition deleted' do
        let(:'x-spree-api-key') { secret_api_key.plaintext_token }

        run_test! do
          expect(Spree::CustomFieldDefinition.where(id: product_definition.id)).to be_empty
        end
      end
    end
  end

  path '/api/v3/admin/custom_field_definitions/resource_types' do
    get 'List what custom fields can be attached to' do
      tags 'Custom Field Definitions'
      produces 'application/json'
      security [api_key: [], bearer_auth: []]
      description <<~DESC
        The resources a definition can describe, from the server's own
        registry (`Spree.custom_fields.enabled_resources`).

        Read this rather than carrying a list: a resource an extension
        registers appears here without a client release, and a `resource_type`
        that is not listed is refused on create.

        `resource_type` is the value to send; `name` is what a merchant calls
        it — send the value back verbatim rather than deriving it from the name.
      DESC
      admin_scope :read, :settings

      admin_sdk_example 'custom-field-definitions/resource-types'

      parameter name: 'x-spree-api-key', in: :header, type: :string, required: true
      parameter name: :Authorization, in: :header, type: :string, required: true

      response '200', 'resource types found' do
        let(:'x-spree-api-key') { secret_api_key.plaintext_token }

        schema type: :object,
               properties: {
                 data: {
                   type: :array,
                   items: {
                     type: :object,
                     properties: {
                       resource_type: { type: :string, example: 'seller' },
                       name: { type: :string, example: 'Sellers' },
                       storefront_writable: { type: :boolean, example: false }
                     }
                   }
                 }
               }

        run_test!
      end
    end
  end

end
