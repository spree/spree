# frozen_string_literal: true

require 'swagger_helper'
require 'spree/testing_support/label_provider'

RSpec.describe 'Admin Order Fulfillments API', type: :request, swagger_doc: 'api-reference/admin.yaml' do
  use_record_fixtures

  include_context 'API v3 Admin'

  let!(:order) { spree_orders(:ready_to_ship) }
  let!(:shipment) { order.fulfillments.first }
  let(:Authorization) { "Bearer #{admin_jwt_token}" }

  # What the API reference shows for this order.
  before do
    order.update_columns(number: 'R123456789')
    shipment.update_columns(number: 'R123456789-F1')
    spree_products(:ready_to_ship_goods).update_columns(name: 'Denim Shirt', slug: 'denim-shirt')
    spree_variants(:ready_to_ship_goods).update_columns(sku: 'DENIM-SHIRT')
  end

  path '/api/v3/admin/orders/{order_id}/fulfillments' do
    let(:order_id) { order.prefixed_id }

    get 'List fulfillments' do
      tags 'Fulfillments'
      produces 'application/json'
      security [{ api_key: [], bearer_auth: [] }]
      description 'Returns all shipments for an order.'
      admin_scope :read, :fulfillments

      admin_sdk_example 'order-fulfillments/list'

      parameter name: 'x-spree-api-key', in: :header, type: :string, required: true
      parameter name: :Authorization, in: :header, type: :string, required: true,
                description: 'Bearer token for admin authentication'
      parameter name: :order_id, in: :path, type: :string, required: true,
                description: 'Order ID'
      parameter name: :expand, in: :query, type: :string, required: false,
                description: 'Comma-separated associations to expand (e.g., inventory_units, stock_location, shipping_rates). Use dot notation for nested expand (max 4 levels).'
      parameter name: :fields, in: :query, type: :string, required: false,
                description: 'Comma-separated list of fields to include (e.g., number,status,tracking,cost). id is always included.'
      filter_parameters_for

      response '200', 'fulfillments found' do
        let(:'x-spree-api-key') { secret_api_key.plaintext_token }

        run_test! do |response|
          data = JSON.parse(response.body)
          expect(data['data']).to be_an(Array)
          expect(data['data'].length).to eq(1)
        end
      end
    end

    post 'Create a fulfillment' do
      tags 'Fulfillments'
      consumes 'application/json'
      produces 'application/json'
      security [{ api_key: [], bearer_auth: [] }]
      description 'Manually creates a fulfillment on a completed order, bypassing order routing — for example to mirror a shipment handled by an external carrier or 3PL. ' \
                  'Moves the requested line item quantities out of their current fulfillments; when `items` is omitted, every not-yet-shipped unit is moved. ' \
                  'Exchange and claim replacements are moved only out of a named `source_fulfillment_id`, which is how a canceled replacement is sent again. ' \
                  "Pass `status: 'shipped'` to register an already-shipped fulfillment (fires shipped webhooks and freezes cost/carrier). " \
                  'When `delivery_method_id` is omitted, the fulfillment inherits the delivery method and cost of the source fulfillment(s) it fully drains — keeping the order total unchanged; ' \
                  'partially drained splits get no carrier when shipped, and pending fulfillments are otherwise (re)priced by the standard rate engine, which selects the lowest-cost available rate. ' \
                  'Pass `cost` to set an explicit shipping cost instead (e.g. the 3PL price) — note this changes the order total and payment state, ' \
                  "and is guaranteed to persist only with `status: 'shipped'` (pending fulfillments are re-priced by the rate engine)."
      admin_scope :write, :fulfillments

      admin_sdk_example 'order-fulfillments/create'

      parameter name: 'x-spree-api-key', in: :header, type: :string, required: true
      parameter name: :Authorization, in: :header, type: :string, required: true,
                description: 'Bearer token for admin authentication'
      parameter name: :order_id, in: :path, type: :string, required: true,
                description: 'Order ID'
      request_body_for

      response '201', 'fulfillment created' do
        let(:'x-spree-api-key') { secret_api_key.plaintext_token }
        let(:body) do
          {
            stock_location_id: shipment.stock_location.prefixed_id,
            tracking: 'INPOST-12345',
            status: 'shipped'
          }
        end

        run_test! do |response|
          data = JSON.parse(response.body)
          expect(data['id']).to start_with('ful_')
          expect(data['tracking']).to eq('INPOST-12345')
          expect(data['status']).to eq('fulfilled')
        end
      end

      response '422', 'order not completed' do
        let(:'x-spree-api-key') { secret_api_key.plaintext_token }
        let(:draft_order) { spree_orders(:draft) }
        let(:order_id) { draft_order.prefixed_id }
        let(:body) { { stock_location_id: draft_order.fulfillments.first.stock_location.prefixed_id } }

        run_test! do |response|
          data = JSON.parse(response.body)
          expect(data['error']['message']).to eq(I18n.t('spree.fulfillments.errors.order_not_completed'))
        end
      end
    end
  end

  path '/api/v3/admin/orders/{order_id}/fulfillments/{id}' do
    let(:order_id) { order.prefixed_id }
    let(:id) { shipment.prefixed_id }

    get 'Show a shipment' do
      tags 'Fulfillments'
      produces 'application/json'
      security [{ api_key: [], bearer_auth: [] }]
      description 'Returns details of a specific shipment.'
      admin_scope :read, :fulfillments

      admin_sdk_example 'order-fulfillments/get'

      parameter name: 'x-spree-api-key', in: :header, type: :string, required: true
      parameter name: :Authorization, in: :header, type: :string, required: true,
                description: 'Bearer token for admin authentication'
      parameter name: :order_id, in: :path, type: :string, required: true,
                description: 'Order ID'
      parameter name: :id, in: :path, type: :string, required: true,
                description: 'Fulfillment ID'
      parameter name: :expand, in: :query, type: :string, required: false,
                description: 'Comma-separated associations to expand (e.g., inventory_units, stock_location, shipping_rates). Use dot notation for nested expand (max 4 levels).'
      parameter name: :fields, in: :query, type: :string, required: false,
                description: 'Comma-separated list of fields to include (e.g., number,status,tracking,cost). id is always included.'

      response '200', 'shipment found' do
        let(:'x-spree-api-key') { secret_api_key.plaintext_token }

        run_test! do |response|
          data = JSON.parse(response.body)
          expect(data['id']).to eq(shipment.prefixed_id)
          expect(data['number']).to be_present
        end
      end
    end

    patch 'Update a shipment' do
      tags 'Fulfillments'
      consumes 'application/json'
      produces 'application/json'
      security [{ api_key: [], bearer_auth: [] }]
      description 'Updates a fulfillment (tracking, delivery rate).'
      admin_scope :write, :fulfillments

      admin_sdk_example 'order-fulfillments/update'

      parameter name: 'x-spree-api-key', in: :header, type: :string, required: true
      parameter name: :Authorization, in: :header, type: :string, required: true,
                description: 'Bearer token for admin authentication'
      parameter name: :order_id, in: :path, type: :string, required: true,
                description: 'Order ID'
      parameter name: :id, in: :path, type: :string, required: true,
                description: 'Fulfillment ID'
      request_body_for

      response '200', 'shipment updated' do
        let(:'x-spree-api-key') { secret_api_key.plaintext_token }
        let(:body) { { tracking: '1Z999AA10123456784' } }

        run_test! do |response|
          data = JSON.parse(response.body)
          expect(data['tracking']).to eq('1Z999AA10123456784')
        end
      end
    end
  end

  path '/api/v3/admin/orders/{order_id}/fulfillments/{id}/fulfill' do
    patch 'Fulfill a fulfillment' do
      tags 'Fulfillments'
      consumes 'application/json'
      produces 'application/json'
      security [{ api_key: [], bearer_auth: [] }]
      description 'Marks a fulfillment as fulfilled.'
      admin_scope :write, :fulfillments

      admin_sdk_example 'order-fulfillments/fulfill'

      parameter name: 'x-spree-api-key', in: :header, type: :string, required: true
      parameter name: :Authorization, in: :header, type: :string, required: true,
                description: 'Bearer token for admin authentication'
      parameter name: :order_id, in: :path, type: :string, required: true,
                description: 'Order ID'
      parameter name: :id, in: :path, type: :string, required: true,
                description: 'Fulfillment ID'
      request_body_for(required: false)

      response '200', 'fulfillment fulfilled' do
        let(:'x-spree-api-key') { secret_api_key.plaintext_token }
        let(:order_id) { order.prefixed_id }
        let(:id) { shipment.prefixed_id }
        let(:body) { { tracking: '1Z999AA10123456784', notify_customer: false } }

        before do
          shipment.update!(status: 'unfulfilled')
        end

        run_test! do |response|
          data = JSON.parse(response.body)
          expect(data['status']).to eq('fulfilled')
          expect(data['tracking']).to eq('1Z999AA10123456784')
        end
      end
    end
  end

  path '/api/v3/admin/orders/{order_id}/fulfillments/{id}/mark_delivered' do
    patch 'Mark a fulfillment delivered' do
      tags 'Fulfillments'
      produces 'application/json'
      consumes 'application/json'
      security [{ api_key: [], bearer_auth: [] }]
      description 'Records that the customer received the goods. Only a fulfilled shipment can be marked delivered.'
      admin_scope :write, :fulfillments

      admin_sdk_example 'order-fulfillments/mark-delivered'

      parameter name: 'x-spree-api-key', in: :header, type: :string, required: true
      parameter name: :Authorization, in: :header, type: :string, required: true,
                description: 'Bearer token for admin authentication'
      parameter name: :order_id, in: :path, type: :string, required: true,
                description: 'Order ID'
      parameter name: :id, in: :path, type: :string, required: true,
                description: 'Fulfillment ID'
      request_body_for

      response '200', 'fulfillment delivered' do
        let(:'x-spree-api-key') { secret_api_key.plaintext_token }
        let(:order_id) { order.prefixed_id }
        let(:id) { shipment.prefixed_id }
        let(:body) { {} }

        before { Spree.fulfillment_fulfill_workflow.call(fulfillment: shipment) }

        run_test! do |response|
          data = JSON.parse(response.body)
          expect(data['status']).to eq('delivered')
          expect(data['delivered_at']).to be_present
        end
      end

      response '422', 'fulfillment has not shipped' do
        let(:'x-spree-api-key') { secret_api_key.plaintext_token }
        let(:order_id) { order.prefixed_id }
        let(:id) { shipment.prefixed_id }
        let(:body) { {} }

        run_test!
      end
    end
  end

  path '/api/v3/admin/orders/{order_id}/fulfillments/{id}/cancel' do
    patch 'Cancel a fulfillment' do
      tags 'Fulfillments'
      produces 'application/json'
      security [{ api_key: [], bearer_auth: [] }]
      description 'Cancels a fulfillment.'
      admin_scope :write, :fulfillments

      admin_sdk_example 'order-fulfillments/cancel'

      parameter name: 'x-spree-api-key', in: :header, type: :string, required: true
      parameter name: :Authorization, in: :header, type: :string, required: true,
                description: 'Bearer token for admin authentication'
      parameter name: :order_id, in: :path, type: :string, required: true,
                description: 'Order ID'
      parameter name: :id, in: :path, type: :string, required: true,
                description: 'Fulfillment ID'

      response '200', 'fulfillment canceled' do
        let(:'x-spree-api-key') { secret_api_key.plaintext_token }
        let(:order_id) { order.prefixed_id }
        let(:id) { shipment.prefixed_id }

        run_test! do |response|
          data = JSON.parse(response.body)
          expect(data['status']).to eq('canceled')
        end
      end
    end
  end

  path '/api/v3/admin/orders/{order_id}/fulfillments/{id}/split' do
    patch 'Split a fulfillment' do
      tags 'Fulfillments'
      consumes 'application/json'
      produces 'application/json'
      security [{ api_key: [], bearer_auth: [] }]
      description 'Moves units of one variant from this fulfillment onto a new one, optionally at a different stock location. ' \
                  'Answers 422 when the fulfillment does not hold the variant, or holds fewer units of it than `quantity`.'
      admin_scope :write, :fulfillments

      admin_sdk_example 'order-fulfillments/split'

      parameter name: 'x-spree-api-key', in: :header, type: :string, required: true
      parameter name: :Authorization, in: :header, type: :string, required: true,
                description: 'Bearer token for admin authentication'
      parameter name: :order_id, in: :path, type: :string, required: true,
                description: 'Order ID'
      parameter name: :id, in: :path, type: :string, required: true,
                description: 'Fulfillment ID'
      request_body_for

      response '200', 'fulfillment split' do
        let(:'x-spree-api-key') { secret_api_key.plaintext_token }
        let(:order_id) { order.prefixed_id }
        let(:id) { shipment.prefixed_id }
        let(:variant) { shipment.inventory_units.first.variant }
        let(:stock_location) do
          Spree::StockLocation.create!(
            country_code: 'US',
            state_code: 'NY',
            active: true,
            backorderable_default: true,
            propagate_all_variants: false,
            name: 'Warehouse 2'
          )
        end
        let(:body) { { variant_id: variant.prefixed_id, quantity: 1, stock_location_id: stock_location.prefixed_id } }

        before do
          stock_location.stock_levels.find_or_create_by(variant: variant).set_count_on_hand(10)
        end

        schema SwaggerSchemaHelpers.list(SwaggerSchemaHelpers.ref('Fulfillment'))

        run_test! do |response|
          data = JSON.parse(response.body)
          expect(data['data']).to be_an(Array)
        end
      end

      response '422', 'quantity is more than the fulfillment holds of the variant' do
        let(:'x-spree-api-key') { secret_api_key.plaintext_token }
        let(:order_id) { order.prefixed_id }
        let(:id) { shipment.prefixed_id }
        let(:held_quantity) { shipment.fulfillment_items.where(variant: variant).sum(:quantity) }
        let(:variant) { shipment.fulfillment_items.first.variant }
        let(:body) { { variant_id: variant.prefixed_id, quantity: held_quantity + 1 } }

        schema '$ref' => '#/components/schemas/ErrorResponse'

        run_test! do |response|
          expect(JSON.parse(response.body)['error']['message']).to start_with('Quantity is more than')
        end
      end
    end
  end
end
