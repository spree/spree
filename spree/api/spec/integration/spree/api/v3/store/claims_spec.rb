# frozen_string_literal: true

require 'swagger_helper'

RSpec.describe 'Order Claims API', type: :request, swagger_doc: 'api-reference/store.yaml' do
  use_record_fixtures

  include_context 'API v3 Store'

  let(:order) { spree_orders(:shipped).tap { |order| order.update!(customer: user) } }
  let!(:claim) do
    line_item = order.line_items.first
    Spree::Claim.create!(
      order: order, store: store, memo: 'Arrived with a cracked screen',
      claim_line_items: [
        Spree::ClaimLineItem.new(
          line_item: line_item, variant: line_item.variant, quantity: 1, refund_amount: line_item.price, description: 'Screen is cracked'
        )
      ]
    )
  end

  path '/api/v3/store/orders/{order_id}/claims' do
    parameter name: :order_id, in: :path, type: :string, required: true, description: 'Order prefixed ID'

    get 'List claims' do
      tags 'Orders'
      produces 'application/json'
      security [{ api_key: [], bearer_auth: [] }, { api_key: [], order_token: [] }]
      description 'The damage or missing-item claims opened on one of the customer\'s orders, newest first. Accessible via JWT or the order token header for guests.'

      parameter name: 'x-spree-api-key', in: :header, type: :string, required: true
      parameter name: 'Authorization', in: :header, type: :string, required: false,
                description: 'Bearer token for authenticated customers'
      parameter name: 'x-spree-token', in: :header, type: :string, required: false,
                description: 'Order token for guest access'
      filter_parameters_for

      response '200', 'claims listed (guest via order token)' do
        let(:order) { spree_orders(:shipped).tap { |order| order.update!(customer: nil, email: 'guest@example.com') } }
        let(:'x-spree-api-key') { api_key.token }
        let(:'x-spree-token') { order.token }
        let(:order_id) { order.prefixed_id }

        schema SwaggerSchemaHelpers.paginated('Claim')

        run_test! do |response|
          expect(JSON.parse(response.body)['data'].pluck('id')).to eq([claim.prefixed_id])
        end
      end

      response '200', 'claims listed' do
        let(:'x-spree-api-key') { api_key.token }
        let(:'Authorization') { "Bearer #{jwt_token}" }
        let(:order_id) { order.prefixed_id }

        schema SwaggerSchemaHelpers.paginated('Claim')

        run_test! do |response|
          expect(JSON.parse(response.body)['data'].map { |row| row['id'] }).to eq([claim.prefixed_id])
        end
      end
    end

    post 'Open a claim' do
      tags 'Orders'
      consumes 'application/json'
      produces 'application/json'
      security [{ api_key: [], bearer_auth: [] }, { api_key: [], order_token: [] }]
      description 'Reports a damaged, missing or wrong item on one of the customer\'s orders. Approving, denying and resolving it are the merchant\'s. Accessible via JWT or the order token header for guests.'

      parameter name: 'x-spree-api-key', in: :header, type: :string, required: true
      parameter name: 'Authorization', in: :header, type: :string, required: false,
                description: 'Bearer token for authenticated customers'
      parameter name: 'x-spree-token', in: :header, type: :string, required: false,
                description: 'Order token for guest access'
      request_body_for

      response '201', 'claim opened (guest via order token)' do
        let(:claimable_order) { spree_orders(:other_shipped).tap { |order| order.update!(customer: nil, email: 'guest@example.com') } }
        let(:'x-spree-api-key') { api_key.token }
        let(:'x-spree-token') { claimable_order.token }
        let(:order_id) { claimable_order.prefixed_id }
        let(:body) { { items: [{ line_item_id: claimable_order.line_items.first.prefixed_id, quantity: 1 }], memo: 'Box was crushed in transit' } }

        schema '$ref' => '#/components/schemas/Claim'

        run_test! do |response|
          expect(JSON.parse(response.body)['id']).to start_with('claim_')
        end
      end

      response '201', 'claim opened' do
        let(:'x-spree-api-key') { api_key.token }
        let(:'Authorization') { "Bearer #{jwt_token}" }
        let(:claimable_order) { spree_orders(:other_shipped).tap { |order| order.update!(customer: user) } }
        let(:order_id) { claimable_order.prefixed_id }
        let(:claim_reason) { Spree::ClaimReason.create!(name: 'Arrived damaged', store: store) }
        let(:body) do
          {
            items: [{ line_item_id: claimable_order.line_items.first.prefixed_id, quantity: 1, description: 'Arrived with a cracked screen' }],
            reason_id: claim_reason.prefixed_id,
            memo: 'Box was crushed in transit'
          }
        end

        schema '$ref' => '#/components/schemas/Claim'

        run_test! do |response|
          expect(JSON.parse(response.body)['id']).to start_with('claim_')
        end
      end
    end
  end

  path '/api/v3/store/orders/{order_id}/claims/{id}' do
    parameter name: :order_id, in: :path, type: :string, required: true, description: 'Order prefixed ID'
    parameter name: :id, in: :path, type: :string, required: true, description: 'Claim prefixed ID'

    get 'Get a claim' do
      tags 'Orders'
      produces 'application/json'
      security [{ api_key: [], bearer_auth: [] }, { api_key: [], order_token: [] }]
      description "One claim opened on one of the customer's orders. Accessible via JWT or the order token header for guests."

      parameter name: 'x-spree-api-key', in: :header, type: :string, required: true
      parameter name: 'Authorization', in: :header, type: :string, required: false,
                description: 'Bearer token for authenticated customers'
      parameter name: 'x-spree-token', in: :header, type: :string, required: false,
                description: 'Order token for guest access'

      response '200', 'claim found (guest via order token)' do
        let(:order) { spree_orders(:shipped).tap { |order| order.update!(customer: nil, email: 'guest@example.com') } }
        let(:'x-spree-api-key') { api_key.token }
        let(:'x-spree-token') { order.token }
        let(:order_id) { order.prefixed_id }
        let(:id) { claim.prefixed_id }

        schema '$ref' => '#/components/schemas/Claim'

        run_test! do |response|
          expect(JSON.parse(response.body)['id']).to eq(claim.prefixed_id)
        end
      end

      response '200', 'claim found' do
        let(:'x-spree-api-key') { api_key.token }
        let(:Authorization) { "Bearer #{jwt_token}" }
        let(:order_id) { order.prefixed_id }
        let(:id) { claim.prefixed_id }

        schema '$ref' => '#/components/schemas/Claim'

        run_test! do |response|
          expect(JSON.parse(response.body)['id']).to eq(claim.prefixed_id)
        end
      end
    end
  end
end
