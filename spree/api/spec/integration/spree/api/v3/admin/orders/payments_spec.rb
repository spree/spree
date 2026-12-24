# frozen_string_literal: true

require 'swagger_helper'

RSpec.describe 'Admin Order Payments API', type: :request, swagger_doc: 'api-reference/admin.yaml' do
  use_record_fixtures

  include_context 'API v3 Admin'

  let!(:order) { spree_orders(:ready_to_ship) }
  let!(:payment) { order.payments.first }
  let(:Authorization) { "Bearer #{admin_jwt_token}" }

  # What the API reference shows for this payment.
  before { payment.update_columns(number: 'R123456789-P1') }

  path '/api/v3/admin/orders/{order_id}/payments' do
    let(:order_id) { order.prefixed_id }

    get 'List payments' do
      tags 'Payments'
      produces 'application/json'
      security [api_key: [], bearer_auth: []]
      description 'Returns all payments for an order.'
      admin_scope :read, :payments

      admin_sdk_example 'order-payments/list'

      parameter name: 'x-spree-api-key', in: :header, type: :string, required: true
      parameter name: :Authorization, in: :header, type: :string, required: true,
                description: 'Bearer token for admin authentication'
      parameter name: :order_id, in: :path, type: :string, required: true,
                description: 'Order ID'
      parameter name: :expand, in: :query, type: :string, required: false,
                description: 'Comma-separated associations to expand (e.g., payment_method, source). Use dot notation for nested expand (max 4 levels).'
      parameter name: :fields, in: :query, type: :string, required: false,
                description: 'Comma-separated list of fields to include (e.g., amount,status,number,response_code). id is always included.'
      filter_parameters_for

      response '200', 'payments found' do
        let(:'x-spree-api-key') { secret_api_key.plaintext_token }

        run_test! do |response|
          data = JSON.parse(response.body)
          expect(data['data']).to be_an(Array)
          expect(data['data'].length).to be >= 1
        end
      end
    end

    post 'Create a payment' do
      tags 'Payments'
      consumes 'application/json'
      produces 'application/json'
      security [api_key: [], bearer_auth: []]
      description 'Records a payment on the order, for the amount given or, by default, what the order still owes after the ' \
                  'payments already recorded on it (failed, invalid and void payments don\'t count). The order\'s other payments ' \
                  'are left as they are. The payment starts uncaptured (`checkout`) and counts towards the paid total once it is ' \
                  'captured.'
      admin_scope :write, :payments

      admin_sdk_example 'order-payments/create'

      parameter name: 'x-spree-api-key', in: :header, type: :string, required: true
      parameter name: :Authorization, in: :header, type: :string, required: true,
                description: 'Bearer token for admin authentication'
      parameter name: :order_id, in: :path, type: :string, required: true,
                description: 'Order ID'
      request_body_for

      response '201', 'payment created' do
        let(:'x-spree-api-key') { secret_api_key.plaintext_token }
        let(:order_without_payment) { spree_orders(:placed).tap { |order| order.update!(number: 'R987654321') } }
        let(:order_id) { order_without_payment.prefixed_id }
        let(:payment_method) { Spree::PaymentMethod::Check.create!(name: 'Bank transfer') }
        let(:body) { { payment_method_id: payment_method.prefixed_id, amount: order_without_payment.total } }

        run_test! do |response|
          data = JSON.parse(response.body)
          expect(data['status']).to be_present
        end
      end
    end
  end

  path '/api/v3/admin/orders/{order_id}/payments/{id}' do
    let(:order_id) { order.prefixed_id }
    let(:id) { payment.prefixed_id }

    get 'Show a payment' do
      tags 'Payments'
      produces 'application/json'
      security [api_key: [], bearer_auth: []]
      description 'Returns details of a specific payment.'
      admin_scope :read, :payments

      admin_sdk_example 'order-payments/get'

      parameter name: 'x-spree-api-key', in: :header, type: :string, required: true
      parameter name: :Authorization, in: :header, type: :string, required: true,
                description: 'Bearer token for admin authentication'
      parameter name: :order_id, in: :path, type: :string, required: true,
                description: 'Order ID'
      parameter name: :id, in: :path, type: :string, required: true,
                description: 'Payment ID'
      parameter name: :expand, in: :query, type: :string, required: false,
                description: 'Comma-separated associations to expand (e.g., payment_method, source). Use dot notation for nested expand (max 4 levels).'
      parameter name: :fields, in: :query, type: :string, required: false,
                description: 'Comma-separated list of fields to include (e.g., amount,status,number,response_code). id is always included.'

      response '200', 'payment found' do
        let(:'x-spree-api-key') { secret_api_key.plaintext_token }

        run_test! do |response|
          data = JSON.parse(response.body)
          expect(data['id']).to eq(payment.prefixed_id)
          expect(data).to have_key('requested_action')
          expect(data).to include('failure_kind' => nil)
        end
      end
    end
  end

  path '/api/v3/admin/orders/{order_id}/payments/{id}/capture' do
    patch 'Capture a payment' do
      tags 'Payments'
      consumes 'application/json'
      produces 'application/json'
      security [api_key: [], bearer_auth: []]
      description 'Captures an authorized (`pending`) payment, in full or for part of its amount. An uncaptured (`checkout`) ' \
                  'payment can be captured only when its payment method needs no authorization first. A capture may take at ' \
                  'most what the order still owes after its other captured payments. A larger `amount` is refused. With no ' \
                  '`amount`, the capture takes the authorized amount, or what is owed when that is less, and releases the ' \
                  'rest of the authorization. Any capture is refused once nothing is owed. A captured payment counts ' \
                  'towards the order\'s paid total.'
      admin_scope :write, :payments

      admin_sdk_example 'order-payments/capture'

      parameter name: 'x-spree-api-key', in: :header, type: :string, required: true
      parameter name: :Authorization, in: :header, type: :string, required: true,
                description: 'Bearer token for admin authentication'
      parameter name: :order_id, in: :path, type: :string, required: true,
                description: 'Order ID'
      parameter name: :id, in: :path, type: :string, required: true,
                description: 'Payment ID'
      request_body_for(required: false)

      response '200', 'payment captured' do
        let(:'x-spree-api-key') { secret_api_key.plaintext_token }
        let(:order_id) { order.prefixed_id }
        let(:id) { payment.prefixed_id }
        let(:body) { { amount: Spree::Money::Rounding.format(payment.amount, payment.currency) } }

        before do
          payment.update_column(:status, 'pending') if payment.status != 'pending'
        end

        run_test! do |response|
          data = JSON.parse(response.body)
          expect(data['id']).to eq(payment.prefixed_id)
          expect(data['status']).to eq('completed')
          expect(payment.reload.status).to eq('completed')
        end
      end

      response '422', 'capture failed' do
        let(:'x-spree-api-key') { secret_api_key.plaintext_token }
        let(:order_id) { order.prefixed_id }
        let(:id) { payment.prefixed_id }
        let(:body) { {} }

        before do
          # Bogus gateway forces a failure when the authorization doesn't start with `BGS-`.
          payment.update_columns(status: 'pending', response_code: 'INVALID-AUTH')
        end

        schema '$ref' => '#/components/schemas/ErrorResponse'

        run_test! do |response|
          data = JSON.parse(response.body)
          expect(data['error']['message']).to eq('Bogus Gateway: Forced failure')
          expect(payment.reload.status).to eq('failed')
        end
      end
    end
  end

  path '/api/v3/admin/orders/{order_id}/payments/{id}/authorize' do
    patch 'Authorize a payment' do
      tags 'Payments'
      produces 'application/json'
      security [api_key: [], bearer_auth: []]
      description 'Authorizes a payment on its saved card, with no buyer present, so the amount is held on the card ' \
                  'until the payment is captured. Use it for a payment staff added and have not charged yet, or after a ' \
                  'decline, or when the provider never answered: a provider that keys its requests, such as Adyen, ' \
                  'returns its first answer instead of charging twice. Only a payment whose `can_authorize` is true, ' \
                  'one never authorized, can be authorized. To take the money, capture the payment; a capture also ' \
                  'authorizes such a payment first, and retries a capture that failed.'
      admin_scope :write, :payments

      admin_sdk_example 'order-payments/authorize'

      parameter name: 'x-spree-api-key', in: :header, type: :string, required: true
      parameter name: :Authorization, in: :header, type: :string, required: true,
                description: 'Bearer token for admin authentication'
      parameter name: :order_id, in: :path, type: :string, required: true,
                description: 'Order ID'
      parameter name: :id, in: :path, type: :string, required: true,
                description: 'Payment ID'

      let(:customer) { spree_customers(:jane) }
      let(:retried_order) { spree_orders(:placed).tap { |order| order.update!(customer: customer) } }
      let(:saved_card) do
        Spree::CreditCard.create!(
          name: 'Spree Commerce',
          number: '4111111111111111',
          month: 12,
          year: 1.year.from_now.year,
          verification_value: 123,
          cc_type: 'visa',
          customer: customer,
          payment_method: payment.payment_method,
          gateway_customer_profile_id: 'BGS-RETRY'
        )
      end
      let(:failed_payment) do
        Spree::Payment.create!(
          order: retried_order,
          payment_method: payment.payment_method,
          source: saved_card,
          amount: retried_order.total,
          status: 'failed',
          response_code: nil
        )
      end

      response '200', 'payment authorized' do
        let(:'x-spree-api-key') { secret_api_key.plaintext_token }
        let(:order_id) { retried_order.prefixed_id }
        let(:id) { failed_payment.prefixed_id }

        run_test! do |response|
          data = JSON.parse(response.body)
          expect(data['id']).to eq(failed_payment.prefixed_id)
          expect(data['status']).to eq('pending')
          expect(failed_payment.reload.status).to eq('pending')
        end
      end

      response '422', 'payment cannot be authorized' do
        let(:'x-spree-api-key') { secret_api_key.plaintext_token }
        let(:order_id) { order.prefixed_id }
        let(:id) { payment.prefixed_id }

        schema '$ref' => '#/components/schemas/ErrorResponse'

        run_test! do |response|
          data = JSON.parse(response.body)
          expect(data['error']['message']).to eq('Only a payment charged on a saved card and never authorized can be authorized.')
        end
      end
    end
  end

  path '/api/v3/admin/orders/{order_id}/payments/{id}/void' do
    patch 'Void a payment' do
      tags 'Payments'
      produces 'application/json'
      security [api_key: [], bearer_auth: []]
      description 'Voids a payment.'
      admin_scope :write, :payments

      admin_sdk_example 'order-payments/void'

      parameter name: 'x-spree-api-key', in: :header, type: :string, required: true
      parameter name: :Authorization, in: :header, type: :string, required: true,
                description: 'Bearer token for admin authentication'
      parameter name: :order_id, in: :path, type: :string, required: true,
                description: 'Order ID'
      parameter name: :id, in: :path, type: :string, required: true,
                description: 'Payment ID'

      response '200', 'payment voided' do
        let(:'x-spree-api-key') { secret_api_key.plaintext_token }
        let(:order_id) { order.prefixed_id }
        let(:id) { payment.prefixed_id }

        run_test! do |response|
          data = JSON.parse(response.body)
          expect(data['id']).to eq(payment.prefixed_id)
          expect(data['status']).to eq('void')
          expect(payment.reload.status).to eq('void')
        end
      end
    end
  end
end
