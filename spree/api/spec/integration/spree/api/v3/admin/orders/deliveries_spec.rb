# frozen_string_literal: true

require 'swagger_helper'

RSpec.describe 'Admin Deliveries API', type: :request, swagger_doc: 'api-reference/admin.yaml' do
  use_record_fixtures

  include_context 'API v3 Admin'

  let!(:order) { spree_orders(:ready_to_ship) }
  let!(:shipment) { order.fulfillments.first }
  let(:Authorization) { "Bearer #{admin_jwt_token}" }

  path '/api/v3/admin/orders/{order_id}/fulfillments/{fulfillment_id}/deliveries' do
    let(:order_id) { order.prefixed_id }
    let(:fulfillment_id) { shipment.prefixed_id }

    get 'List deliveries' do
      tags 'Deliveries'
      produces 'application/json'
      security [{ api_key: [], bearer_auth: [] }]
      description 'The consignments of a parcel — one per tracking number, each with the carrier status last reported.'
      admin_scope :read, :fulfillments

      admin_sdk_example 'order-deliveries/list'

      parameter name: 'x-spree-api-key', in: :header, type: :string, required: true
      parameter name: :Authorization, in: :header, type: :string, required: true,
                description: 'Bearer token for admin authentication'
      parameter name: :order_id, in: :path, type: :string, required: true, description: 'Order ID'
      parameter name: :fulfillment_id, in: :path, type: :string, required: true, description: 'Fulfillment ID'
      filter_parameters_for

      response '200', 'deliveries found' do
        let(:'x-spree-api-key') { secret_api_key.plaintext_token }

        run_test! do |response|
          data = JSON.parse(response.body)
          expect(data['data'].first['status']).to eq('pending')
        end
      end
    end

    post 'Record a delivery' do
      tags 'Deliveries'
      consumes 'application/json'
      produces 'application/json'
      security [{ api_key: [], bearer_auth: [] }]
      description 'Adds a tracked consignment to a parcel — a second box, or a freight PRO number covering several pallets. The carrier is free text.'
      admin_scope :write, :fulfillments

      admin_sdk_example 'order-deliveries/create'

      parameter name: 'x-spree-api-key', in: :header, type: :string, required: true
      parameter name: :Authorization, in: :header, type: :string, required: true,
                description: 'Bearer token for admin authentication'
      parameter name: :order_id, in: :path, type: :string, required: true, description: 'Order ID'
      parameter name: :fulfillment_id, in: :path, type: :string, required: true, description: 'Fulfillment ID'
      request_body_for

      response '201', 'delivery recorded' do
        let(:'x-spree-api-key') { secret_api_key.plaintext_token }
        let(:body) { { tracking_number: '1Z879E930346834440' } }

        run_test! do |response|
          data = JSON.parse(response.body)
          expect(data['carrier']).to eq('ups')
          expect(data['status']).to eq('pending')
        end
      end

      response '422', 'tracking number already recorded on this parcel' do
        let(:'x-spree-api-key') { secret_api_key.plaintext_token }
        let(:body) { { tracking_number: shipment.tracking } }

        run_test!
      end
    end
  end

  path '/api/v3/admin/orders/{order_id}/fulfillments/{fulfillment_id}/deliveries/{id}' do
    let(:order_id) { order.prefixed_id }
    let(:fulfillment_id) { shipment.prefixed_id }
    let(:id) { shipment.deliveries.first.prefixed_id }

    patch 'Correct a delivery' do
      tags 'Deliveries'
      consumes 'application/json'
      produces 'application/json'
      security [{ api_key: [], bearer_auth: [] }]
      description 'Corrects the tracking number, carrier or link. A corrected number starts the carrier journey over.'
      admin_scope :write, :fulfillments

      admin_sdk_example 'order-deliveries/update'

      parameter name: 'x-spree-api-key', in: :header, type: :string, required: true
      parameter name: :Authorization, in: :header, type: :string, required: true,
                description: 'Bearer token for admin authentication'
      parameter name: :order_id, in: :path, type: :string, required: true, description: 'Order ID'
      parameter name: :fulfillment_id, in: :path, type: :string, required: true, description: 'Fulfillment ID'
      parameter name: :id, in: :path, type: :string, required: true, description: 'Delivery ID'
      request_body_for

      response '200', 'delivery updated' do
        let(:'x-spree-api-key') { secret_api_key.plaintext_token }
        let(:body) { { tracking_number: 'CORRECTED-1' } }

        run_test! do |response|
          data = JSON.parse(response.body)
          expect(data['tracking_number']).to eq('CORRECTED-1')
        end
      end
    end

    delete 'Delete a delivery' do
      tags 'Deliveries'
      produces 'application/json'
      security [{ api_key: [], bearer_auth: [] }]
      description 'Removes a hand-entered consignment. One a label minted is refused — refund the label instead.'
      admin_scope :write, :fulfillments

      admin_sdk_example 'order-deliveries/delete'

      parameter name: 'x-spree-api-key', in: :header, type: :string, required: true
      parameter name: :Authorization, in: :header, type: :string, required: true,
                description: 'Bearer token for admin authentication'
      parameter name: :order_id, in: :path, type: :string, required: true, description: 'Order ID'
      parameter name: :fulfillment_id, in: :path, type: :string, required: true, description: 'Fulfillment ID'
      parameter name: :id, in: :path, type: :string, required: true, description: 'Delivery ID'

      response '204', 'delivery deleted' do
        let(:'x-spree-api-key') { secret_api_key.plaintext_token }

        run_test!
      end
    end
  end

  path '/api/v3/admin/orders/{order_id}/fulfillments/{fulfillment_id}/deliveries/{id}/mark_delivered' do
    patch 'Mark a delivery delivered' do
      tags 'Deliveries'
      consumes 'application/json'
      produces 'application/json'
      security [{ api_key: [], bearer_auth: [] }]
      description 'Staff confirming one consignment arrived. The parcel becomes delivered once every one of its consignments has.'
      admin_scope :write, :fulfillments

      admin_sdk_example 'order-deliveries/mark-delivered'

      parameter name: 'x-spree-api-key', in: :header, type: :string, required: true
      parameter name: :Authorization, in: :header, type: :string, required: true,
                description: 'Bearer token for admin authentication'
      parameter name: :order_id, in: :path, type: :string, required: true, description: 'Order ID'
      parameter name: :fulfillment_id, in: :path, type: :string, required: true, description: 'Fulfillment ID'
      parameter name: :id, in: :path, type: :string, required: true, description: 'Delivery ID'
      request_body_for

      response '200', 'delivery marked delivered' do
        let(:'x-spree-api-key') { secret_api_key.plaintext_token }
        let(:order_id) { order.prefixed_id }
        let(:fulfillment_id) { shipment.prefixed_id }
        let(:id) { shipment.deliveries.first.prefixed_id }
        let(:body) { {} }

        before { Spree.fulfillment_fulfill_workflow.call(fulfillment: shipment) }

        run_test! do |response|
          data = JSON.parse(response.body)
          expect(data['status']).to eq('delivered')
          expect(data['delivered_at']).to be_present
        end
      end
    end
  end
end
