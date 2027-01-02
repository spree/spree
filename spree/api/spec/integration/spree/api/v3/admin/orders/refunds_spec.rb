# frozen_string_literal: true

require 'swagger_helper'

RSpec.describe 'Admin Order Refunds API', type: :request, swagger_doc: 'api-reference/admin.yaml' do
  use_record_fixtures

  include_context 'API v3 Admin'

  let!(:order) { spree_orders(:ready_to_ship) }
  let!(:payment) { order.payments.first }
  let!(:refund_reason) { Spree::RefundReason.create!(name: 'Refund for return 1') }
  let(:Authorization) { "Bearer #{admin_jwt_token}" }

  path '/api/v3/admin/orders/{order_id}/refunds' do
    let(:order_id) { order.prefixed_id }

    get 'List refunds' do
      tags 'Refunds'
      produces 'application/json'
      security [api_key: [], bearer_auth: []]
      description 'Returns all refunds for an order.'
      admin_scope :read, :refunds

      admin_sdk_example 'order-refunds/list'

      parameter name: 'x-spree-api-key', in: :header, type: :string, required: true
      parameter name: :Authorization, in: :header, type: :string, required: true,
                description: 'Bearer token for admin authentication'
      parameter name: :order_id, in: :path, type: :string, required: true,
                description: 'Order ID'
      parameter name: :expand, in: :query, type: :string, required: false,
                description: 'Comma-separated associations to expand (e.g., payment, refund_reason). Use dot notation for nested expand (max 4 levels).'
      parameter name: :fields, in: :query, type: :string, required: false,
                description: 'Comma-separated list of fields to include (e.g., amount,reason,transaction_id). id is always included.'
      filter_parameters_for

      response '200', 'refunds found' do
        let(:'x-spree-api-key') { secret_api_key.plaintext_token }

        run_test! do |response|
          data = JSON.parse(response.body)
          expect(data['data']).to be_an(Array)
        end
      end
    end

    post 'Create a refund' do
      tags 'Refunds'
      consumes 'application/json'
      produces 'application/json'
      security [api_key: [], bearer_auth: []]
      description 'Creates a refund for a payment on the order. The refund is automatically processed via the payment gateway. ' \
                  'To pay back a return, name it as `originator_id`: the refund is linked to it and the return is marked refunded.'
      admin_scope :write, :refunds

      admin_sdk_example 'order-refunds/create'

      parameter name: 'x-spree-api-key', in: :header, type: :string, required: true
      parameter name: :Authorization, in: :header, type: :string, required: true,
                description: 'Bearer token for admin authentication'
      parameter name: :order_id, in: :path, type: :string, required: true,
                description: 'Order ID'
      request_body_for

      response '201', 'refund created' do
        let(:'x-spree-api-key') { secret_api_key.plaintext_token }
        let(:body) { { payment_id: payment.prefixed_id, amount: '5.00', refund_reason_id: refund_reason.prefixed_id } }

        run_test! do |response|
          data = JSON.parse(response.body)
          expect(data['amount']).to eq('5.00')
          expect(data['status']).to eq('completed')
          expect(data).to have_key('failure_reason')
        end
      end

      response '422', 'amount missing' do
        let(:'x-spree-api-key') { secret_api_key.plaintext_token }
        let(:body) { { payment_id: payment.prefixed_id } }

        run_test!
      end
    end
  end
end
