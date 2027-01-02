# frozen_string_literal: true

require 'swagger_helper'
require 'ssrf_filter'
require 'spree/testing_support/label_provider'
require 'ssrf_filter'

RSpec.describe 'Admin Shipping Labels API', type: :request, swagger_doc: 'api-reference/admin.yaml' do
  use_record_fixtures

  include_context 'API v3 Admin'

  let!(:order) { spree_orders(:ready_to_ship) }
  let!(:shipment) { order.fulfillments.first }
  let(:Authorization) { "Bearer #{admin_jwt_token}" }
  let(:signed_file) do
    ActiveStorage::Blob.create_and_upload!(
      io: StringIO.new("%PDF-1.4\n%label\n"), filename: 'label.pdf', content_type: 'application/pdf',
      service_name: Spree.private_storage_service_name
    ).signed_id
  end

  path '/api/v3/admin/orders/{order_id}/fulfillments/{fulfillment_id}/labels' do
    let(:order_id) { order.prefixed_id }
    let(:fulfillment_id) { shipment.prefixed_id }

    get 'List shipping labels' do
      tags 'Shipping Labels'
      produces 'application/json'
      security [{ api_key: [], bearer_auth: [] }]
      description 'Every label bought or uploaded for a parcel, refunded ones included.'
      admin_scope :read, :fulfillments

      admin_sdk_example 'order-labels/list'

      parameter name: 'x-spree-api-key', in: :header, type: :string, required: true
      parameter name: :Authorization, in: :header, type: :string, required: true,
                description: 'Bearer token for admin authentication'
      parameter name: :order_id, in: :path, type: :string, required: true, description: 'Order ID'
      parameter name: :fulfillment_id, in: :path, type: :string, required: true, description: 'Fulfillment ID'
      filter_parameters_for

      response '200', 'labels found' do
        let(:'x-spree-api-key') { secret_api_key.plaintext_token }

        before do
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
            owner: shipment,
            store: store
          )
        end

        run_test! do |response|
          data = JSON.parse(response.body)
          expect(data['data'].first['source']).to eq('purchased')
        end
      end
    end

    post 'Buy or record a shipping label' do
      tags 'Shipping Labels'
      operationId 'shipping_labels_purchase'
      consumes 'application/json'
      produces 'application/json'
      security [{ api_key: [], bearer_auth: [] }]
      description 'With no body, buys the label through the parcel\'s carrier account. With a `file`, records a label bought elsewhere. Either way the tracking number becomes a delivery on the parcel.'
      admin_scope :write, :fulfillments

      admin_sdk_example 'order-labels/create'

      parameter name: 'x-spree-api-key', in: :header, type: :string, required: true
      parameter name: :Authorization, in: :header, type: :string, required: true,
                description: 'Bearer token for admin authentication'
      parameter name: :order_id, in: :path, type: :string, required: true, description: 'Order ID'
      parameter name: :fulfillment_id, in: :path, type: :string, required: true, description: 'Fulfillment ID'
      request_body_for

      response '201', 'label purchased' do
        let(:'x-spree-api-key') { secret_api_key.plaintext_token }
        let(:body) { {} }

        before do
          shipment.deliveries.destroy_all
          allow(SsrfFilter).to receive(:get).and_raise(SocketError.new('offline'))
          allow_any_instance_of(Spree::Fulfillment).to receive(:provider).
            and_return(Spree::TestingSupport::LabelProvider.new)
        end

        run_test! do |response|
          data = JSON.parse(response.body)
          expect(data['source']).to eq('purchased')
          expect(data['status']).to eq('purchased')
          expect(data['tracking_number']).to be_present
        end
      end

      response '422', 'provider does not produce labels' do
        let(:'x-spree-api-key') { secret_api_key.plaintext_token }
        let(:body) { {} }

        run_test!
      end
    end
  end

  path '/api/v3/admin/orders/{order_id}/fulfillments/{fulfillment_id}/labels/{id}' do
    let(:order_id) { order.prefixed_id }
    let(:fulfillment_id) { shipment.prefixed_id }
    let!(:shipping_label) do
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
        owner: shipment,
        store: store
      )
    end
    let(:id) { shipping_label.prefixed_id }

    get 'Get a shipping label' do
      tags 'Shipping Labels'
      produces 'application/json'
      security [{ api_key: [], bearer_auth: [] }]
      description 'One label, with what it cost and where to print it from.'
      admin_scope :read, :fulfillments

      admin_sdk_example 'order-labels/get'

      parameter name: 'x-spree-api-key', in: :header, type: :string, required: true
      parameter name: :Authorization, in: :header, type: :string, required: true,
                description: 'Bearer token for admin authentication'
      parameter name: :order_id, in: :path, type: :string, required: true, description: 'Order ID'
      parameter name: :fulfillment_id, in: :path, type: :string, required: true, description: 'Fulfillment ID'
      parameter name: :id, in: :path, type: :string, required: true, description: 'Shipping label ID'

      response '200', 'label found' do
        let(:'x-spree-api-key') { secret_api_key.plaintext_token }

        run_test! do |response|
          data = JSON.parse(response.body)
          expect(data['id']).to eq(shipping_label.prefixed_id)
          expect(data['source']).to eq('uploaded')
        end
      end
    end

    delete 'Delete an uploaded label' do
      tags 'Shipping Labels'
      produces 'application/json'
      security [{ api_key: [], bearer_auth: [] }]
      description 'Removes an uploaded label. A purchased label is refunded instead, so the postage history stays honest.'
      admin_scope :write, :fulfillments

      admin_sdk_example 'order-labels/delete'

      parameter name: 'x-spree-api-key', in: :header, type: :string, required: true
      parameter name: :Authorization, in: :header, type: :string, required: true,
                description: 'Bearer token for admin authentication'
      parameter name: :order_id, in: :path, type: :string, required: true, description: 'Order ID'
      parameter name: :fulfillment_id, in: :path, type: :string, required: true, description: 'Fulfillment ID'
      parameter name: :id, in: :path, type: :string, required: true, description: 'Shipping label ID'

      response '204', 'label deleted' do
        let(:'x-spree-api-key') { secret_api_key.plaintext_token }

        run_test!
      end
    end
  end

  path '/api/v3/admin/orders/{order_id}/fulfillments/{fulfillment_id}/labels/{id}/refund' do
    patch 'Refund a shipping label' do
      tags 'Shipping Labels'
      produces 'application/json'
      security [{ api_key: [], bearer_auth: [] }]
      description 'Asks the carrier to refund a purchased label. The consignment it minted is removed when the parcel never shipped.'
      admin_scope :write, :fulfillments

      admin_sdk_example 'order-labels/refund'

      parameter name: 'x-spree-api-key', in: :header, type: :string, required: true
      parameter name: :Authorization, in: :header, type: :string, required: true,
                description: 'Bearer token for admin authentication'
      parameter name: :order_id, in: :path, type: :string, required: true, description: 'Order ID'
      parameter name: :fulfillment_id, in: :path, type: :string, required: true, description: 'Fulfillment ID'
      parameter name: :id, in: :path, type: :string, required: true, description: 'Shipping label ID'

      response '200', 'refund filed' do
        let(:'x-spree-api-key') { secret_api_key.plaintext_token }
        let(:order_id) { order.prefixed_id }
        let(:fulfillment_id) { shipment.prefixed_id }
        let(:shipping_label) do
          tracking = { tracking_number: '1Z879E930346834440', carrier: 'ups' }
          Spree::ShippingLabel.create!(
            owner: shipment, store: store, source: 'purchased', status: 'purchased', service: 'Ground',
            external_id: 'shp_1', cost: 7.25, currency: 'USD', format: 'pdf', **tracking
          ).tap do |label|
            Spree::Delivery.create!(owner: shipment, store: store, shipping_label: label, status: 'pending', **tracking)
            shipment.deliveries.reset
          end
        end
        let(:id) { shipping_label.prefixed_id }

        before do
          allow_any_instance_of(Spree::Fulfillment).to receive(:provider).
            and_return(Spree::TestingSupport::LabelProvider.new)
        end

        run_test! do |response|
          data = JSON.parse(response.body)
          expect(data['status']).to eq('refunded')
        end
      end

      response '422', 'uploaded labels cannot be refunded' do
        let(:'x-spree-api-key') { secret_api_key.plaintext_token }
        let(:order_id) { order.prefixed_id }
        let(:fulfillment_id) { shipment.prefixed_id }
        let(:shipping_label) do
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
            owner: shipment,
            store: store
          )
        end
        let(:id) { shipping_label.prefixed_id }

        run_test!
      end
    end
  end
end
