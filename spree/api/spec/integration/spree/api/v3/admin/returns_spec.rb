# frozen_string_literal: true

require 'swagger_helper'
require 'spree/testing_support/label_provider'

RSpec.describe 'Admin Returns API', type: :request, swagger_doc: 'api-reference/admin.yaml' do
  use_record_fixtures

  include_context 'API v3 Admin'

  let!(:record) { create_return }
  let(:Authorization) { "Bearer #{admin_jwt_token}" }
  let(:'x-spree-api-key') { secret_api_key.plaintext_token }
  let(:order) { record.order }
  let(:order_id) { order.prefixed_id }

  def create_return(**attributes)
    fulfillment_item = spree_orders(:shipped).fulfillment_items.first
    line = Spree::ReturnLineItem.new(
      fulfillment_item: fulfillment_item, line_item: fulfillment_item.line_item, variant: fulfillment_item.variant, quantity: 1
    )
    Spree::Return.create!(
      order: spree_orders(:shipped), store: store, stock_location: spree_stock_locations(:warehouse),
      memo: 'Item did not fit', return_line_items: [line], **attributes
    )
  end

  path '/api/v3/admin/returns' do
    get 'List returns' do
      tags 'Orders'
      produces 'application/json'
      security [api_key: [], bearer_auth: []]
      description 'Every return in the store, across all orders.'
      admin_scope :read, :orders

      admin_sdk_example 'returns/list'

      parameter name: 'x-spree-api-key', in: :header, type: :string, required: true
      parameter name: :Authorization, in: :header, type: :string, required: true
      parameter name: :page, in: :query, type: :integer, required: false, description: 'Page number'
      parameter name: :limit, in: :query, type: :integer, required: false, description: 'Number of records per page'
      filter_parameters_for

      response '200', 'returns listed' do
        schema SwaggerSchemaHelpers.paginated('Return')

        run_test! do |response|
          expect(JSON.parse(response.body)['data'].map { |row| row['id'] }).to include(record.prefixed_id)
        end
      end
    end
  end

  path '/api/v3/admin/orders/{order_id}/returns' do
    get 'List order returns' do
      tags 'Orders'
      produces 'application/json'
      security [api_key: [], bearer_auth: []]
      description 'The returns opened on one order.'
      admin_scope :read, :orders

      admin_sdk_example 'order-returns/list'

      parameter name: 'x-spree-api-key', in: :header, type: :string, required: true
      parameter name: :Authorization, in: :header, type: :string, required: true
      parameter name: :order_id, in: :path, type: :string, required: true, description: 'Order prefixed ID'
      parameter name: :page, in: :query, type: :integer, required: false, description: 'Page number'
      parameter name: :limit, in: :query, type: :integer, required: false, description: 'Number of records per page'
      filter_parameters_for

      response '200', 'returns listed' do
        let(:order_id) { record.order.prefixed_id }

        schema SwaggerSchemaHelpers.paginated('Return')

        run_test! do |response|
          expect(JSON.parse(response.body)['data'].map { |row| row['id'] }).to include(record.prefixed_id)
        end
      end
    end

    post 'Create a return' do
      tags 'Orders'
      consumes 'application/json'
      produces 'application/json'
      security [api_key: [], bearer_auth: []]
      description 'Opens a return on a completed order for fulfilled units the customer is sending back.'
      admin_scope :write, :orders

      admin_sdk_example 'order-returns/create'

      parameter name: 'x-spree-api-key', in: :header, type: :string, required: true
      parameter name: :Authorization, in: :header, type: :string, required: true
      parameter name: :order_id, in: :path, type: :string, required: true, description: 'Order prefixed ID'
      request_body_for

      response '201', 'return opened' do
        let(:order) { spree_orders(:other_shipped) }
        let(:body) do
          { memo: 'Too small', items: [{ fulfillment_item_id: order.fulfillment_items.first.prefixed_id, quantity: 1 }] }
        end

        schema '$ref' => '#/components/schemas/Return'

        run_test! do |response|
          data = JSON.parse(response.body)
          expect(data['status']).to eq('requested')
          expect(data['memo']).to eq('Too small')
        end
      end

      response '422', 'more returned than was fulfilled' do
        let(:order) { spree_orders(:other_shipped) }
        let(:body) { { items: [{ fulfillment_item_id: order.fulfillment_items.first.prefixed_id, quantity: 99 }] } }

        schema '$ref' => '#/components/schemas/ErrorResponse'

        run_test!
      end
    end
  end

  path '/api/v3/admin/orders/{order_id}/returns/{id}' do
    patch 'Update a return' do
      tags 'Orders'
      consumes 'application/json'
      produces 'application/json'
      security [api_key: [], bearer_auth: []]
      description 'Edits the warehouse, reason, memo or metadata of a return. Its status moves only through the approve, receive, refund and cancel actions.'
      admin_scope :write, :orders

      admin_sdk_example 'order-returns/update'

      parameter name: 'x-spree-api-key', in: :header, type: :string, required: true
      parameter name: :Authorization, in: :header, type: :string, required: true
      parameter name: :order_id, in: :path, type: :string, required: true, description: 'Order prefixed ID'
      parameter name: :id, in: :path, type: :string, required: true, description: 'Return prefixed ID'
      request_body_for

      response '200', 'return updated' do
        let(:id) { record.prefixed_id }
        let(:reason) { Spree::ReturnReason.create!(name: 'Too small', store: store) }
        let(:body) { { memo: 'Customer shipped it back with a tracking number', reason_id: reason.prefixed_id } }

        schema '$ref' => '#/components/schemas/Return'

        run_test! do |response|
          expect(JSON.parse(response.body)['memo']).to eq('Customer shipped it back with a tracking number')
          expect(record.reload.reason).to eq(reason)
        end
      end
    end
  end

  path '/api/v3/admin/orders/{order_id}/returns/{id}/approve' do
    patch 'Approve a return' do
      tags 'Orders'
      admin_sdk_example 'order-returns/approve'
      produces 'application/json'
      security [api_key: [], bearer_auth: []]
      description 'Accepts a requested return so the customer can send the goods back. Only a requested return can be approved; receive it once the goods arrive.'
      admin_scope :write, :orders

      parameter name: 'x-spree-api-key', in: :header, type: :string, required: true
      parameter name: :Authorization, in: :header, type: :string, required: true
      parameter name: :order_id, in: :path, type: :string, required: true, description: 'Order prefixed ID'
      parameter name: :id, in: :path, type: :string, required: true, description: 'Return prefixed ID'

      response '200', 'return approved' do
        let(:id) { record.prefixed_id }

        schema '$ref' => '#/components/schemas/Return'

        run_test! do |response|
          expect(JSON.parse(response.body)['status']).to eq('approved')
        end
      end

      response '422', 'the return is not requested' do
        let!(:record) { create_return(status: 'approved', approved_at: Time.current) }
        let(:id) { record.prefixed_id }

        schema '$ref' => '#/components/schemas/ErrorResponse'

        run_test!
      end
    end
  end

  path '/api/v3/admin/orders/{order_id}/returns/{id}/receive' do
    patch 'Receive a return' do
      tags 'Orders'
      consumes 'application/json'
      produces 'application/json'
      security [api_key: [], bearer_auth: []]
      description 'Records what arrived on an approved return, or on a received one with units still to come. ' \
                  'Omit `items` to receive every unit still to come as resellable; send rows for a partial or damaged receipt, ' \
                  'naming a line twice to receive part of it as resellable and part not. Receive again as more units arrive.'
      admin_scope :write, :orders

      admin_sdk_example 'order-returns/receive'

      parameter name: 'x-spree-api-key', in: :header, type: :string, required: true
      parameter name: :Authorization, in: :header, type: :string, required: true
      parameter name: :order_id, in: :path, type: :string, required: true, description: 'Order prefixed ID'
      parameter name: :id, in: :path, type: :string, required: true, description: 'Return prefixed ID'
      request_body_for(required: false)

      response '200', 'return received' do
        let!(:record) { create_return(status: 'approved', approved_at: Time.current) }
        let(:id) { record.prefixed_id }
        let(:line) { record.return_line_items.first }
        let(:body) do
          {
            items: [
              { return_line_item_id: line.prefixed_id, quantity: 2, resellable: true },
              { return_line_item_id: line.prefixed_id, quantity: 1, resellable: false }
            ]
          }
        end

        before do
          line.fulfillment_item.update_columns(quantity: 3)
          line.update!(quantity: 3)
        end

        schema '$ref' => '#/components/schemas/Return'

        run_test! do |response|
          data = JSON.parse(response.body)
          expect(data['status']).to eq('received')
          expect(line.reload.attributes.slice('received_quantity', 'resellable_quantity', 'resellable')).
            to eq('received_quantity' => 3, 'resellable_quantity' => 2, 'resellable' => false)
          expect(BigDecimal(data['refund_total'])).to eq(line.total)
        end
      end
    end
  end

  path '/api/v3/admin/orders/{order_id}/returns/{id}/refund' do
    patch 'Refund a return' do
      tags 'Orders'
      consumes 'application/json'
      produces 'application/json'
      security [api_key: [], bearer_auth: []]
      description 'Pays the customer back for a received return, to store credit or through the original payment.'
      admin_scope_note('`write_orders` and `write_refunds`')

      admin_sdk_example 'order-returns/refund'

      parameter name: 'x-spree-api-key', in: :header, type: :string, required: true
      parameter name: :Authorization, in: :header, type: :string, required: true
      parameter name: :order_id, in: :path, type: :string, required: true, description: 'Order prefixed ID'
      parameter name: :id, in: :path, type: :string, required: true, description: 'Return prefixed ID'
      request_body_for(required: false)

      response '200', 'return refunded' do
        let!(:record) do
          create_return(status: 'received', approved_at: 1.day.ago, received_at: Time.current).tap do |record|
            record.return_line_items.first.update!(received_quantity: 1)
          end
        end
        let(:id) { record.prefixed_id }
        let(:body) { { refund_method: 'store_credit' } }

        schema '$ref' => '#/components/schemas/Return'

        run_test! do |response|
          expect(JSON.parse(response.body)['status']).to eq('refunded')
        end
      end
    end
  end

  path '/api/v3/admin/orders/{order_id}/returns/{id}/cancel' do
    patch 'Cancel a return' do
      tags 'Orders'
      consumes 'application/json'
      produces 'application/json'
      security [api_key: [], bearer_auth: []]
      description 'Withdraws a return whose goods have not been received.'
      admin_scope :write, :orders

      admin_sdk_example 'order-returns/cancel'

      parameter name: 'x-spree-api-key', in: :header, type: :string, required: true
      parameter name: :Authorization, in: :header, type: :string, required: true
      parameter name: :order_id, in: :path, type: :string, required: true, description: 'Order prefixed ID'
      parameter name: :id, in: :path, type: :string, required: true, description: 'Return prefixed ID'
      request_body_for(required: false)

      response '200', 'return canceled' do
        let(:id) { record.prefixed_id }
        let(:body) { { reason: 'Customer changed their mind' } }

        schema '$ref' => '#/components/schemas/Return'

        run_test! do |response|
          expect(JSON.parse(response.body)['status']).to eq('canceled')
        end
      end
    end
  end

  path '/api/v3/admin/orders/{order_id}/returns/{return_id}/labels' do
    get 'List return labels' do
      tags 'Orders'
      produces 'application/json'
      security [api_key: [], bearer_auth: []]
      description 'The shipping labels issued for sending one return back to the store.'
      admin_scope :read, :fulfillments

      admin_sdk_example 'order-returns/labels-list'

      parameter name: 'x-spree-api-key', in: :header, type: :string, required: true
      parameter name: :Authorization, in: :header, type: :string, required: true
      parameter name: :order_id, in: :path, type: :string, required: true, description: 'Order prefixed ID'
      parameter name: :return_id, in: :path, type: :string, required: true, description: 'Return prefixed ID'
      parameter name: :page, in: :query, type: :integer, required: false, description: 'Page number'
      parameter name: :limit, in: :query, type: :integer, required: false, description: 'Number of records per page'
      filter_parameters_for

      response '200', 'labels listed' do
        let!(:label) do
          Spree::ShippingLabel.create!(
            source: 'purchased',
            status: 'purchased',
            carrier: 'ups',
            service: 'Ground',
            tracking_number: '1Z879E930346834440',
            external_id: 'shp_1',
            cost: 7.25,
            currency: 'USD',
            format: 'pdf',
            owner: record,
            store: store
          )
        end
        let(:order_id) { record.order.prefixed_id }
        let(:return_id) { record.prefixed_id }

        schema SwaggerSchemaHelpers.paginated('ShippingLabel')

        run_test! do |response|
          expect(JSON.parse(response.body)['data'].map { |row| row['id'] }).to include(label.prefixed_id)
        end
      end
    end
  end

  path '/api/v3/admin/orders/{order_id}/returns/{return_id}/labels/{id}/refund' do
    patch 'Refund a return label' do
      tags 'Orders'
      admin_sdk_example 'order-returns/labels-refund'
      operationId 'return_labels_refund'
      produces 'application/json'
      security [api_key: [], bearer_auth: []]
      description 'Asks the carrier to refund a purchased return label the customer never used, such as when the return is canceled. An uploaded label has nothing to refund.'
      admin_scope :write, :fulfillments

      parameter name: 'x-spree-api-key', in: :header, type: :string, required: true
      parameter name: :Authorization, in: :header, type: :string, required: true
      parameter name: :order_id, in: :path, type: :string, required: true, description: 'Order prefixed ID'
      parameter name: :return_id, in: :path, type: :string, required: true, description: 'Return prefixed ID'
      parameter name: :id, in: :path, type: :string, required: true, description: 'Shipping label prefixed ID'

      let(:order_id) { record.order.prefixed_id }
      let(:return_id) { record.prefixed_id }
      let(:id) { label.prefixed_id }

      response '200', 'refund filed' do
        let!(:label) do
          Spree::ShippingLabel.create!(
            source: 'purchased',
            status: 'purchased',
            carrier: 'ups',
            service: 'Ground',
            tracking_number: '1Z879E930346834440',
            external_id: 'shp_1',
            cost: 7.25,
            currency: 'USD',
            format: 'pdf',
            owner: record,
            store: store
          )
        end

        # The carrier is the return's provider; the test double settles the
        # refund at once instead of calling a real carrier account.
        before do
          allow_any_instance_of(Spree::Return).to receive(:provider).
            and_return(Spree::TestingSupport::LabelProvider.new)
        end

        schema '$ref' => '#/components/schemas/ShippingLabel'

        run_test! do |response|
          expect(JSON.parse(response.body)['status']).to eq('refunded')
        end
      end

      response '422', 'uploaded labels cannot be refunded' do
        let!(:label) do
          Spree::ShippingLabel.create!(
            status: 'purchased',
            carrier: 'ups',
            service: 'Ground',
            tracking_number: '1Z879E930346834440',
            cost: 7.25,
            currency: 'USD',
            format: 'pdf',
            source: 'uploaded',
            external_id: nil,
            owner: record,
            store: store
          )
        end

        schema '$ref' => '#/components/schemas/ErrorResponse'

        run_test!
      end
    end
  end
end
