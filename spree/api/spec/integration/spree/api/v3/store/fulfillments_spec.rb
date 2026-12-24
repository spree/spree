# frozen_string_literal: true

require 'swagger_helper'

RSpec.describe 'Cart Fulfillments API', type: :request, swagger_doc: 'api-reference/store.yaml' do
  use_record_fixtures

  include_context 'API v3 Store'

  let!(:shipping_method) do
    Spree::DeliveryMethod.create!(
      name: 'UPS Ground 1',
      calculator: Spree::Calculator::Shipping::FlatRate.new(preferred_amount: 10)
    )
  end
  let(:cart_customer) { user }
  let!(:order) do
    spree_carts(:filled).tap { |cart| cart.update!(customer: cart_customer) }.tap do |o|
      o.update!(email: user.email, ship_address: spree_addresses(:home))
      o.rebuild_fulfillments!
      o.fulfillments.first.refresh_rates
      o.set_fulfillments_cost
      o.reload
    end
  end
  let!(:fulfillment) { order.fulfillments.first }
  let(:cart_id) { order.prefixed_id }

  path '/api/v3/store/carts/{cart_id}/fulfillments/{id}' do
    patch 'Select delivery rate for fulfillment' do
      tags 'Carts'
      consumes 'application/json'
      produces 'application/json'
      security [{ api_key: [], bearer_auth: [] }, { api_key: [], order_token: [] }]
      description 'Selects a delivery rate for a specific fulfillment and auto-advances checkout.'

      sdk_example 'carts/fulfillments-update'

      parameter name: 'x-spree-api-key', in: :header, type: :string, required: true
      parameter name: 'Authorization', in: :header, type: :string, required: false
      parameter name: :cart_id, in: :path, type: :string, required: true, description: 'Cart prefixed ID'
      parameter name: :id, in: :path, type: :string, required: true, description: 'Fulfillment ID'
      parameter name: 'x-spree-token', in: :header, type: :string, required: false, description: 'Order token for guest access'
      request_body_for

      response '200', 'delivery rate selected (guest via cart token)' do
        let(:cart_customer) { nil }
        let(:'x-spree-api-key') { api_key.token }
        let(:'x-spree-token') { order.token }
        let(:id) { fulfillment.to_param }
        let(:body) { { selected_delivery_rate_id: fulfillment.delivery_rates.first.to_param } }

        schema '$ref' => '#/components/schemas/Cart'

        run_test! do |response|
          expect(JSON.parse(response.body)['number']).to eq(order.number)
        end
      end

      response '200', 'delivery rate selected, returns updated cart' do
        let(:delivery_rate) { fulfillment.delivery_rates.first }
        let(:'x-spree-api-key') { api_key.token }
        let(:'Authorization') { "Bearer #{jwt_token}" }
        let(:id) { fulfillment.to_param }
        let(:body) { { selected_delivery_rate_id: delivery_rate.to_param } }

        schema '$ref' => '#/components/schemas/Cart'

        run_test! do |response|
          data = JSON.parse(response.body)
          expect(data['id']).to start_with('cart_')
          expect(data['number']).to eq(order.number)
        end
      end

      response '404', 'delivery rate not found' do
        let(:'x-spree-api-key') { api_key.token }
        let(:'Authorization') { "Bearer #{jwt_token}" }
        let(:id) { fulfillment.to_param }
        let(:body) { { selected_delivery_rate_id: 'dr_invalid' } }

        schema '$ref' => '#/components/schemas/ErrorResponse'

        run_test!
      end
    end
  end
end
