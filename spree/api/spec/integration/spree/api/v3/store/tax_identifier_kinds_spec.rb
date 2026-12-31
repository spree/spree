# frozen_string_literal: true

require 'swagger_helper'

RSpec.describe 'Tax Identifier Kinds API', type: :request, swagger_doc: 'api-reference/store.yaml' do
  include_context 'API v3 Store'

  path '/api/v3/store/tax_identifier_kinds' do
    get 'List tax number kinds' do
      tags 'Store'
      produces 'application/json'
      security [api_key: []]
      description <<~DESC
        The kinds of tax number a form can offer, with their names in the language of the
        request: those Spree has names for, and any an extension checks. Guests can read them on
        every channel, because the business sign-up form needs them.
      DESC

      sdk_example 'tax-identifier-kinds/list'

      parameter name: 'x-spree-api-key', in: :header, type: :string, required: true

      response '200', 'kinds listed' do
        let(:'x-spree-api-key') { api_key.token }

        schema SwaggerSchemaHelpers.list(SwaggerSchemaHelpers.ref('TaxIdentifierKind'))

        run_test! { |response| expect(JSON.parse(response.body)['data']).to include('kind' => 'eu_vat', 'name' => 'EU VAT') }
      end
    end
  end
end
