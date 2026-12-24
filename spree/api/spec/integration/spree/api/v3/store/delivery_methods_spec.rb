# frozen_string_literal: true

require 'swagger_helper'

RSpec.describe 'Store Delivery Methods API', type: :request, swagger_doc: 'api-reference/store.yaml' do
  use_record_fixtures

  include_context 'API v3 Store'

  let(:'x-spree-api-key') { api_key.token }

  path '/api/v3/store/delivery_methods' do
    get 'List delivery methods' do
      tags 'Delivery'
      produces 'application/json'
      security [api_key: []]
      description 'Storefront-visible delivery methods. Filter by fulfillment_type to discover pickup options.'

      sdk_example 'delivery-methods/list'

      parameter name: 'x-spree-api-key', in: :header, type: :string, required: true
      parameter name: :fulfillment_type, in: :query, type: :string, required: false,
                description: 'Filter: shipping, digital, pickup'
      filter_parameters_for

      response '200', 'delivery methods found' do
        before do
          Spree::DeliveryMethod.create!(
            calculator: Spree::Calculator::Shipping::FlatRate.new(preferred_amount: 10),
            name: 'Standard'
          )
          Spree::DeliveryMethod.create!(
            fulfillment_provider: 'Spree::FulfillmentProvider::Pickup',
            calculator: Spree::Calculator::Shipping::FlatRate.new(preferred_amount: 0),
            name: 'Store pickup'
          )
        end

        let(:fulfillment_type) { 'pickup' }

        run_test! do |response|
          data = JSON.parse(response.body)
          expect(data['data'].map { |row| row['name'] }).to eq(['Store pickup'])
        end
      end
    end
  end

  path '/api/v3/store/delivery_methods/{id}/pickup_locations' do
    get 'List pickup locations' do
      tags 'Delivery'
      produces 'application/json'
      security [{ api_key: [] }, { api_key: [], bearer_auth: [] }, { api_key: [], order_token: [] }]
      description <<~DESC
        Pickup-enabled stock locations for a pickup delivery method. Pass cart_id to keep only locations that can fulfill the whole cart from local stock.
        Naming a cart needs access to it: the JWT of the customer it belongs to, or the cart's token in the x-spree-token header.
      DESC

      sdk_example 'delivery-methods/pickup-locations'

      parameter name: 'x-spree-api-key', in: :header, type: :string, required: true
      parameter name: :id, in: :path, type: :string, required: true, description: 'Delivery method prefixed ID'
      parameter name: :cart_id, in: :query, type: :string, required: false, description: 'Cart prefixed ID for availability filtering'
      parameter name: 'Authorization', in: :header, type: :string, required: false,
                description: 'Bearer token for authenticated customers, when cart_id is sent'
      parameter name: 'x-spree-token', in: :header, type: :string, required: false,
                description: 'Cart token for guest access, when cart_id is sent'

      response '200', 'pickup locations for a cart (guest via cart token)' do
        let(:cart) { spree_carts(:filled) }
        let(:id) do
          Spree::DeliveryMethod.create!(
            fulfillment_provider: 'Spree::FulfillmentProvider::Pickup',
            calculator: Spree::Calculator::Shipping::FlatRate.new(preferred_amount: 0),
            name: 'Store pickup'
          ).prefixed_id
        end
        let(:cart_id) { cart.prefixed_id }
        let(:'x-spree-token') { cart.token }

        before do
          Spree::StockLocation.create!(
            country_code: 'US',
            state_code: 'NY',
            active: true,
            backorderable_default: true,
            propagate_all_variants: false,
            name: 'Downtown',
            pickup_enabled: true,
            pickup_stock_policy: 'any'
          )
        end

        schema SwaggerSchemaHelpers.list(SwaggerSchemaHelpers.ref('StockLocation'))

        run_test! do |response|
          expect(JSON.parse(response.body)['data'].pluck('name')).to include('Downtown')
        end
      end

      response '200', 'pickup locations found' do
        let(:pickup_method) do
          Spree::DeliveryMethod.create!(
            fulfillment_provider: 'Spree::FulfillmentProvider::Pickup',
            calculator: Spree::Calculator::Shipping::FlatRate.new(preferred_amount: 0),
            name: 'Store pickup'
          )
        end
        let(:id) { pickup_method.prefixed_id }

        before do
          Spree::StockLocation.create!(
            country_code: 'US',
            state_code: 'NY',
            active: true,
            backorderable_default: true,
            propagate_all_variants: false,
            name: 'Downtown',
            pickup_enabled: true
          )
        end

        schema SwaggerSchemaHelpers.list(SwaggerSchemaHelpers.ref('StockLocation'))

        run_test! do |response|
          data = JSON.parse(response.body)
          expect(data['data'].map { |row| row['name'] }).to include('Downtown')
        end
      end
    end
  end
end
