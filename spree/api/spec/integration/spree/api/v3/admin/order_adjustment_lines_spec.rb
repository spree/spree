# frozen_string_literal: true

require 'swagger_helper'

RSpec.describe 'Admin Order Adjustment Lines API', type: :request, swagger_doc: 'api-reference/admin.yaml' do
  use_record_fixtures

  include_context 'API v3 Admin'

  let!(:order) { spree_orders(:placed) }
  let(:line_item) { order.line_items.first }
  let(:order_id) { order.prefixed_id }
  let(:Authorization) { "Bearer #{admin_jwt_token}" }
  let(:'x-spree-api-key') { secret_api_key.plaintext_token }

  path '/api/v3/admin/orders/{order_id}/tax_lines' do
    get 'List tax lines' do
      tags 'Orders'
      produces 'application/json'
      security [api_key: [], bearer_auth: []]
      description 'Typed tax rows on the order. Read-only — written exclusively by the tax provider.'
      admin_scope :read, :orders

      admin_sdk_example 'orders/tax-lines-list'

      parameter name: 'x-spree-api-key', in: :header, type: :string, required: true
      parameter name: :Authorization, in: :header, type: :string, required: true
      parameter name: :order_id, in: :path, type: :string, required: true, description: 'Order prefixed ID'
      filter_parameters_for

      response '200', 'tax lines found' do
        before do
          Spree::TaxLine.create!(
            provider_id: 'internal',
            order: order,
            line_item: line_item,
            amount: 1.5,
            rate: 0.15,
            label: 'VAT 15%'
          )
        end

        run_test! do |response|
          data = JSON.parse(response.body)
          expect(data['data'].first['label']).to eq('VAT 15%')
        end
      end
    end
  end

  path '/api/v3/admin/orders/{order_id}/discounts' do
    get 'List discounts' do
      tags 'Orders'
      produces 'application/json'
      security [api_key: [], bearer_auth: []]
      description 'Typed discount rows (promotion-sourced and manual) on the order.'
      admin_scope :read, :orders

      admin_sdk_example 'orders/discounts-list'

      parameter name: 'x-spree-api-key', in: :header, type: :string, required: true
      parameter name: :Authorization, in: :header, type: :string, required: true
      parameter name: :order_id, in: :path, type: :string, required: true, description: 'Order prefixed ID'
      filter_parameters_for

      response '200', 'discounts found' do
        before { Spree::Discount.create!(order: order, line_item: line_item, amount: -2, label: 'Loyalty', kind: 'manual') }

        run_test! do |response|
          data = JSON.parse(response.body)
          expect(data['data'].first['kind']).to eq('manual')
        end
      end
    end

    post 'Create manual discount' do
      tags 'Orders'
      consumes 'application/json'
      produces 'application/json'
      security [api_key: [], bearer_auth: []]
      description 'Creates a manual discount. With line_item_id a single row is created; without it the amount is distributed ' \
                  'across line items (largest remainder). On a placed order the discount is applied as an order change, ' \
                  "so it is recorded in the order's changes and refused while another change is open."
      admin_scope :write, :orders

      admin_sdk_example 'orders/discounts-create'

      parameter name: 'x-spree-api-key', in: :header, type: :string, required: true
      parameter name: :Authorization, in: :header, type: :string, required: true
      parameter name: :order_id, in: :path, type: :string, required: true, description: 'Order prefixed ID'
      request_body_for

      response '201', 'discount created' do
        let(:body) { { label: 'Appeasement', value: '3.00', value_type: 'flat', line_item_id: line_item.prefixed_id } }

        schema SwaggerSchemaHelpers.list(SwaggerSchemaHelpers.ref('Discount'))

        run_test! do |response|
          data = JSON.parse(response.body)
          expect(data['data'].first['amount']).to eq('-3.00')
        end
      end

      response '422', 'invalid discount' do
        let(:body) { { label: 'Bad', value: -1 } }

        run_test!
      end
    end
  end

  path '/api/v3/admin/orders/{order_id}/discounts/{id}' do
    patch 'Update manual discount' do
      tags 'Orders'
      consumes 'application/json'
      produces 'application/json'
      security [api_key: [], bearer_auth: []]
      description 'Edits the label or amount of a manual discount and re-sums the order totals. ' \
                  'On a placed order the edit is applied as an order change. ' \
                  'Promotion-sourced rows are owned by recalculation and respond 422.'
      admin_scope :write, :orders

      admin_sdk_example 'orders/discounts-update'

      parameter name: 'x-spree-api-key', in: :header, type: :string, required: true
      parameter name: :Authorization, in: :header, type: :string, required: true
      parameter name: :order_id, in: :path, type: :string, required: true, description: 'Order prefixed ID'
      parameter name: :id, in: :path, type: :string, required: true, description: 'Discount prefixed ID'
      request_body_for

      response '200', 'discount updated' do
        let(:discount) do
          Spree::Discount.create!(
            order: order,
            line_item: line_item,
            amount: -2,
            label: 'Loyalty',
            kind: 'manual'
          )
        end
        let(:id) { discount.prefixed_id }
        let(:body) { { label: 'Loyalty reward', amount: '-5.00' } }

        run_test! do |response|
          data = JSON.parse(response.body)
          expect(data['label']).to eq('Loyalty reward')
          expect(data['amount']).to eq('-5.00')
        end
      end
    end
  end

  path '/api/v3/admin/orders/{order_id}/fees' do
    get 'List fees' do
      tags 'Orders'
      produces 'application/json'
      security [api_key: [], bearer_auth: []]
      description "Returns the order's fees, such as surcharges, handling and gift wrap, on the whole order or on one item or delivery."
      admin_scope :read, :orders

      admin_sdk_example 'orders/fees-list'

      parameter name: 'x-spree-api-key', in: :header, type: :string, required: true
      parameter name: :Authorization, in: :header, type: :string, required: true
      parameter name: :order_id, in: :path, type: :string, required: true, description: 'Order prefixed ID'
      filter_parameters_for

      response '200', 'fees found' do
        let!(:fee) { Spree::Fee.create!(order: order, label: 'Gift wrap', kind: 'gift_wrap', amount: '4.00') }

        schema SwaggerSchemaHelpers.paginated('Fee')

        run_test! do |response|
          data = JSON.parse(response.body)
          expect(data['data'].pluck('id')).to include(fee.prefixed_id)
        end
      end
    end

    post 'Create fee' do
      tags 'Orders'
      consumes 'application/json'
      produces 'application/json'
      security [api_key: [], bearer_auth: []]
      description 'Creates a fee (surcharge, handling, gift wrap, COD, payment fee). Order-level when no target is given. ' \
                  'On a placed order it is recorded as an order change, and refused while another change is open.'
      admin_scope :write, :orders

      admin_sdk_example 'orders/fees-create'

      parameter name: 'x-spree-api-key', in: :header, type: :string, required: true
      parameter name: :Authorization, in: :header, type: :string, required: true
      parameter name: :order_id, in: :path, type: :string, required: true, description: 'Order prefixed ID'
      request_body_for

      response '201', 'fee created' do
        let(:body) { { label: 'Gift wrap', amount: '4.00', kind: 'gift_wrap' } }

        run_test! do |response|
          data = JSON.parse(response.body)
          expect(data['label']).to eq('Gift wrap')
          expect(data['amount']).to eq('4.00')
        end
      end

      response '422', 'invalid fee' do
        let(:body) { { label: 'Mystery', amount: '4.00', kind: 'nonsense' } }

        run_test!
      end
    end
  end

  path '/api/v3/admin/orders/{order_id}/fees/{id}' do
    patch 'Update fee' do
      tags 'Orders'
      consumes 'application/json'
      produces 'application/json'
      security [api_key: [], bearer_auth: []]
      description 'Edits the label, amount or kind of a fee and re-sums the order totals. ' \
                  'On a placed order it is recorded as an order change, and refused while another change is open.'
      admin_scope :write, :orders

      admin_sdk_example 'orders/fees-update'

      parameter name: 'x-spree-api-key', in: :header, type: :string, required: true
      parameter name: :Authorization, in: :header, type: :string, required: true
      parameter name: :order_id, in: :path, type: :string, required: true, description: 'Order prefixed ID'
      parameter name: :id, in: :path, type: :string, required: true, description: 'Fee prefixed ID'
      request_body_for

      response '200', 'fee updated' do
        let(:fee) { Spree::Fee.create!(order: order, label: 'Handling', kind: 'handling', amount: '5.00') }
        let(:id) { fee.prefixed_id }
        let(:body) { { amount: '8.00' } }

        schema '$ref' => '#/components/schemas/Fee'

        run_test! do |response|
          expect(JSON.parse(response.body)['amount']).to eq('8.00')
        end
      end
    end
  end
end
