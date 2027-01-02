# frozen_string_literal: true

require 'swagger_helper'

RSpec.describe 'Admin Business Entities API', type: :request, swagger_doc: 'api-reference/admin.yaml' do
  include_context 'API v3 Admin'

  let(:Authorization) { "Bearer #{admin_jwt_token}" }
  let(:'x-spree-api-key') { secret_api_key.plaintext_token }
  # A store's first entity is its default.
  let!(:default_entity) do
    Spree::BusinessEntity.create!(
      name: 'Acme Trading 1 GmbH',
      registration_number: 'HRB 123456',
      address: Spree::Address.new(address1: '1 Lovely Street', city: 'New York', country_code: 'US', state_code: 'NY', postal_code: '10118'),
      store: store
    )
  end
  let!(:entity) do
    Spree::BusinessEntity.create!(
      registration_number: 'HRB 123456',
      address: Spree::Address.new(address1: '2 Lovely Street', city: 'New York', country_code: 'US', state_code: 'NY', postal_code: '10118'),
      store: store,
      name: 'Northwind Trading GmbH'
    )
  end

  path '/api/v3/admin/business_entities' do
    get 'List business entities' do
      tags 'Business Entities'
      produces 'application/json'
      security [api_key: [], bearer_auth: []]
      description <<~DESC
        Returns the companies the store sells as. Each market points at one, and a market that points at none
        uses the default. Their legal details are printed on the invoices Spree generates.
      DESC
      admin_scope :read, :settings
      admin_sdk_example 'business-entities/list'

      parameter name: 'x-spree-api-key', in: :header, type: :string, required: true
      parameter name: :Authorization, in: :header, type: :string, required: true
      parameter name: :page, in: :query, type: :integer, required: false
      parameter name: :limit, in: :query, type: :integer, required: false
      pagination_parameters
      filter_parameters_for

      response '200', 'business entities found' do
        schema SwaggerSchemaHelpers.paginated('BusinessEntity')

        run_test! do |response|
          ids = JSON.parse(response.body)['data'].pluck('id')
          expect(ids).to eq([store.default_business_entity.prefixed_id, entity.prefixed_id])
        end
      end
    end

    post 'Create a business entity' do
      tags 'Business Entities'
      consumes 'application/json'
      produces 'application/json'
      security [api_key: [], bearer_auth: []]
      description <<~DESC
        Adds a company the store sells as. Number formats take the tokens `{year}`, `{month}` and `{number}`;
        the tokens a format uses decide when its numbering restarts. `external_references` holds the id a tax or
        accounting system knows the company by: under `avalara`, the company code of its Avalara account, which
        the Avalara tax provider reports the company's sales under. An id another business entity holds is
        refused with `conflicting_external_reference`: unlike other resources, a create never updates the
        entity that holds it.
      DESC
      admin_scope :write, :settings
      admin_sdk_example 'business-entities/create'

      parameter name: 'x-spree-api-key', in: :header, type: :string, required: true
      parameter name: :Authorization, in: :header, type: :string, required: true
      request_body_for

      response '201', 'business entity created' do
        let(:body) do
          {
            name: 'Northwind France SAS', registration_number: '552 100 554 RCS Paris',
            invoice_number_format: 'FA-{year}-{month}-{number}', consumer_document: 'invoice',
            invoice_title: 'Facture', invoice_footer: 'IBAN FR76 3000 6000 0112 3456 7890 189',
            address: { address1: '12 rue de la Paix', city: 'Paris', postal_code: '75002', country_code: 'FR' },
            tax_identifiers: [{ kind: 'eu_vat', value: 'FR40303265045' }],
            external_references: { avalara: 'NORTHWINDFR' }
          }
        end

        schema '$ref' => '#/components/schemas/BusinessEntity'

        run_test! do |response|
          data = JSON.parse(response.body)
          expect(data).to include(
            'name' => 'Northwind France SAS', 'default' => false, 'invoice_number_format' => 'FA-{year}-{month}-{number}',
            'consumer_document' => 'invoice', 'invoice_title' => 'Facture', 'external_references' => { 'avalara' => 'NORTHWINDFR' }
          )
          expect(data['tax_identifiers']).to contain_exactly(include('kind' => 'eu_vat', 'value' => 'FR40303265045'))
          expect(data['address']).to include('city' => 'Paris', 'country_code' => 'FR')
        end
      end

      response '422', 'number format without the number' do
        let(:body) { { name: 'Northwind France SAS', invoice_number_format: 'FA-{year}' } }

        schema '$ref' => '#/components/schemas/ErrorResponse'

        run_test!
      end
    end
  end

  path '/api/v3/admin/business_entities/{id}' do
    parameter name: :id, in: :path, type: :string, required: true

    get 'Get a business entity' do
      tags 'Business Entities'
      produces 'application/json'
      security [api_key: [], bearer_auth: []]
      admin_scope :read, :settings
      admin_sdk_example 'business-entities/get'

      parameter name: 'x-spree-api-key', in: :header, type: :string, required: true
      parameter name: :Authorization, in: :header, type: :string, required: true

      response '200', 'business entity found' do
        let(:id) { entity.prefixed_id }

        schema '$ref' => '#/components/schemas/BusinessEntity'

        run_test!
      end

      response '404', 'business entity not found' do
        let(:id) { 'bent_missing' }

        schema '$ref' => '#/components/schemas/ErrorResponse'

        run_test!
      end
    end

    patch 'Update a business entity' do
      tags 'Business Entities'
      consumes 'application/json'
      produces 'application/json'
      security [api_key: [], bearer_auth: []]
      description 'Changes apply to invoices issued from now on. An issued invoice keeps the details it was printed with.'
      admin_scope :write, :settings
      admin_sdk_example 'business-entities/update'

      parameter name: 'x-spree-api-key', in: :header, type: :string, required: true
      parameter name: :Authorization, in: :header, type: :string, required: true
      request_body_for

      response '200', 'business entity updated' do
        let(:id) { entity.prefixed_id }
        # One company registered for VAT in two EU countries.
        let(:body) do
          { default: true, tax_identifiers: [{ kind: 'eu_vat', value: 'DE811907980' }, { kind: 'eu_vat', value: 'PL5252344078' }] }
        end

        schema '$ref' => '#/components/schemas/BusinessEntity'

        run_test! do |response|
          data = JSON.parse(response.body)
          expect(data).to include('default' => true)
          expect(data['tax_identifiers'].map { |identifier| identifier.values_at('value', 'country_code') }).
            to contain_exactly(%w[DE811907980 DE], %w[PL5252344078 PL])
          expect(store.reload.default_business_entity).to eq(entity)
        end
      end

      response '422', 'the default entity cannot stop being the default' do
        let(:id) { store.default_business_entity.prefixed_id }
        let(:body) { { default: false } }

        schema '$ref' => '#/components/schemas/ErrorResponse'

        run_test!
      end
    end

    delete 'Delete a business entity' do
      tags 'Business Entities'
      security [api_key: [], bearer_auth: []]
      description <<~DESC
        Its markets go back to the default entity. The default entity cannot be deleted, and neither can one
        that has issued invoices: they print its details.
      DESC
      admin_scope :write, :settings
      admin_sdk_example 'business-entities/delete'

      parameter name: 'x-spree-api-key', in: :header, type: :string, required: true
      parameter name: :Authorization, in: :header, type: :string, required: true

      response '204', 'business entity deleted' do
        let(:id) { entity.prefixed_id }

        run_test!
      end

      response '422', 'the default entity cannot be deleted' do
        let(:id) { store.default_business_entity.prefixed_id }

        schema '$ref' => '#/components/schemas/ErrorResponse'

        run_test!
      end
    end
  end
end
