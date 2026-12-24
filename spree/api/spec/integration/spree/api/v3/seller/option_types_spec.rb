# frozen_string_literal: true

require 'swagger_helper'

RSpec.describe 'Seller Option Types API', type: :request, swagger_doc: 'api-reference/seller.yaml' do
  include_context 'API v3 Seller'

  let!(:option_type) { Spree::OptionType.create!(store: store, name: 'size', label: 'Size') }
  let!(:option_value) { Spree::OptionValue.create!(option_type: option_type, name: 'small', label: 'Small') }

  path '/api/v3/seller/option_types' do
    get 'List option types' do
      tags 'Option Types'
      produces 'application/json'
      security [bearer_auth: []]
      description <<~DESC
        The marketplace's option types (Size, Colour), which a seller builds
        their product's variants from.

        The option types and their values are the marketplace's; a seller
        picks from them when listing, and adds to them only when the
        marketplace allows it (`seller_option_additions` on `GET /me`). Pass
        `expand=option_values` for the values a variant may take, and send
        the chosen option type's `name` and value's `name` as a variant's
        `options`. A product type's `option_type_ids` name the option types
        picking it adds.
      DESC

      seller_sdk_example 'option-types/list'

      parameter name: 'X-Spree-Seller-Id', in: :header, type: :string, required: true
      parameter name: :page, in: :query, type: :integer, required: false, description: 'Page number'
      parameter name: :limit, in: :query, type: :integer, required: false, description: 'Records per page (max 100)'
      parameter name: :expand, in: :query, type: :string, required: false,
                description: 'Comma-separated associations to include. `option_values` adds the values.'
      filter_parameters_for

      response '200', 'option types listed' do
        let(:Authorization) { "Bearer #{seller_jwt_token}" }
        let(:'X-Spree-Seller-Id') { seller.prefixed_id }
        let(:expand) { 'option_values' }

        schema type: :object,
               properties: {
                 data: { type: :array, items: { '$ref' => '#/components/schemas/OptionType' } },
                 meta: { '$ref' => '#/components/schemas/PaginationMeta' }
               },
               required: %w[data meta]

        run_test! do |response|
          data = JSON.parse(response.body)['data']
          size = data.find { |item| item['id'] == option_type.prefixed_id }
          expect(size['option_values'].pluck('name')).to eq(['small'])
        end
      end
    end

    post 'Add an option type' do
      tags 'Option Types'
      consumes 'application/json'
      produces 'application/json'
      security [bearer_auth: []]
      description <<~DESC
        Adds an option type to the marketplace's shared list, for every seller
        to use. Allowed only to an approved seller, and only when the
        marketplace's `seller_option_additions` is `types_and_values`;
        otherwise the answer is a 422 saying the marketplace manages its
        option types.

        A seller only adds: a type whose name already exists is returned with
        200, unchanged. A new type answers 201 and stays out of the
        storefront's filters until the marketplace turns it on. Send `name`
        when the label has no Latin letters.
      DESC

      seller_sdk_example 'option-types/create'

      parameter name: 'X-Spree-Seller-Id', in: :header, type: :string, required: true
      request_body_for

      let(:Authorization) { "Bearer #{seller_jwt_token}" }
      let(:'X-Spree-Seller-Id') { seller.prefixed_id }

      response '201', 'option type added' do
        before { allow_any_instance_of(Spree::Store).to receive(:preferred_seller_option_additions).and_return('types_and_values') }

        let(:body) { { label: 'Material', kind: 'dropdown' } }

        schema '$ref' => '#/components/schemas/OptionType'

        run_test! do |response|
          expect(JSON.parse(response.body)['name']).to eq('material')
        end
      end

      response '422', 'the marketplace manages its option types' do
        let(:body) { { label: 'Material' } }

        schema '$ref' => '#/components/schemas/ErrorResponse'

        run_test!
      end
    end
  end

  path '/api/v3/seller/option_types/{option_type_id}/option_values' do
    post 'Add an option value' do
      tags 'Option Types'
      consumes 'application/json'
      produces 'application/json'
      security [bearer_auth: []]
      description <<~DESC
        Adds a value to one of the marketplace's option types, for every
        seller to use. Allowed only to an approved seller, and only when the
        marketplace's `seller_option_additions` is `values` or
        `types_and_values`; otherwise the answer is a 422 saying the
        marketplace manages its option values.

        A value whose name already exists is returned with 200, unchanged; a
        new one answers 201. Send `name` when the label has no Latin letters.
      DESC

      seller_sdk_example 'option-types/option-values/create'

      parameter name: 'X-Spree-Seller-Id', in: :header, type: :string, required: true
      parameter name: :option_type_id, in: :path, type: :string, required: true, description: 'Option type ID'
      request_body_for

      let(:Authorization) { "Bearer #{seller_jwt_token}" }
      let(:'X-Spree-Seller-Id') { seller.prefixed_id }
      let(:option_type_id) { option_type.prefixed_id }

      response '201', 'option value added' do
        before { allow_any_instance_of(Spree::Store).to receive(:preferred_seller_option_additions).and_return('values') }

        let(:body) { { label: 'Extra large' } }

        schema '$ref' => '#/components/schemas/OptionValue'

        run_test! do |response|
          expect(JSON.parse(response.body)['name']).to eq('extra-large')
        end
      end

      response '200', 'the value already exists' do
        before { allow_any_instance_of(Spree::Store).to receive(:preferred_seller_option_additions).and_return('values') }

        let(:body) { { label: 'Small' } }

        schema '$ref' => '#/components/schemas/OptionValue'

        run_test! do |response|
          expect(JSON.parse(response.body)['id']).to eq(option_value.prefixed_id)
        end
      end

      response '422', 'the marketplace manages its option values' do
        let(:body) { { label: 'Extra large' } }

        schema '$ref' => '#/components/schemas/ErrorResponse'

        run_test!
      end
    end
  end

  path '/api/v3/seller/option_types/{id}' do
    get 'Get an option type' do
      tags 'Option Types'
      produces 'application/json'
      security [bearer_auth: []]

      seller_sdk_example 'option-types/get'

      parameter name: 'X-Spree-Seller-Id', in: :header, type: :string, required: true
      parameter name: :id, in: :path, type: :string, required: true, description: 'Option type ID'
      parameter name: :expand, in: :query, type: :string, required: false,
                description: 'Comma-separated associations to include. `option_values` adds the values.'

      response '200', 'option type found' do
        let(:Authorization) { "Bearer #{seller_jwt_token}" }
        let(:'X-Spree-Seller-Id') { seller.prefixed_id }
        let(:id) { option_type.prefixed_id }
        let(:expand) { 'option_values' }

        schema '$ref' => '#/components/schemas/OptionType'

        run_test! do |response|
          expect(JSON.parse(response.body)['label']).to eq('Size')
        end
      end
    end
  end
end
