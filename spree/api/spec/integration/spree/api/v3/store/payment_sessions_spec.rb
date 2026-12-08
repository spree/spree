# frozen_string_literal: true

require 'swagger_helper'

RSpec.describe 'Cart Payment Sessions API', type: :request, swagger_doc: 'api-reference/store.yaml' do
  include_context 'API v3 Store'

  let!(:order) { create(:cart_with_line_items, store: store, customer: user) }
  let(:payment_method) { create(:bogus_payment_method) }
  let!(:payment_session) do
    create(:bogus_payment_session,
           cart: order, order: nil,
           payment_method: payment_method,
           amount: order.total,
           external_data: { 'client_secret' => 'secret_123' })
  end
  let(:cart_id) { order.prefixed_id }

  owner_note = <<~NOTE.squish
    A guest's cart is authorized by its token. A cart that belongs to a customer needs that customer's JWT,
    because the session is opened against their profile at the payment provider.
  NOTE

  path '/api/v3/store/carts/{cart_id}/payment_sessions' do
    post 'Create payment session' do
      tags 'Carts'
      consumes 'application/json'
      produces 'application/json'
      security [{ api_key: [], bearer_auth: [] }, { api_key: [], order_token: [] }]
      description <<~DESC
        Creates a new payment session for the cart. Delegates to the payment gateway to initialize a provider-specific session
        (e.g. Stripe PaymentIntent, Adyen session, PayPal order). #{owner_note}
      DESC

      sdk_example 'carts/payment-sessions-create'

      parameter name: 'x-spree-api-key', in: :header, type: :string, required: true
      parameter name: 'Authorization', in: :header, type: :string, required: false,
                description: 'Bearer token for authenticated customers'
      parameter name: :cart_id, in: :path, type: :string, required: true, description: 'Cart prefixed ID (e.g., cart_abc123)'
      parameter name: 'x-spree-token', in: :header, type: :string, required: false,
                description: 'Order token for guest access'
      parameter name: 'Idempotency-Key', in: :header, type: :string, required: false,
                description: 'Unique key for request idempotency.'
      request_body_for

      response '201', 'payment session created (guest via cart token)' do
        let!(:order) { create(:cart_with_line_items, store: store, customer: nil) }
        let(:'x-spree-api-key') { api_key.token }
        let(:'x-spree-token') { order.token }
        let(:body) { { payment_method_id: payment_method.prefixed_id } }

        schema '$ref' => '#/components/schemas/PaymentSession'

        run_test! do |response|
          expect(JSON.parse(response.body)['status']).to eq('pending')
        end
      end

      response '401', "a customer's cart, with the cart token alone" do
        let(:'x-spree-api-key') { api_key.token }
        let(:'x-spree-token') { order.token }
        let(:body) { { payment_method_id: payment_method.prefixed_id } }

        schema '$ref' => '#/components/schemas/ErrorResponse'

        run_test!
      end

      response '201', 'payment session created' do
        let(:'x-spree-api-key') { api_key.token }
        let(:'Authorization') { "Bearer #{jwt_token}" }
        let(:body) { { payment_method_id: payment_method.prefixed_id } }

        schema '$ref' => '#/components/schemas/PaymentSession'

        run_test! do |response|
          data = JSON.parse(response.body)
          expect(data['status']).to eq('pending')
          expect(data['payment_method_id']).to eq(payment_method.prefixed_id)
        end
      end
    end
  end

  path '/api/v3/store/carts/{cart_id}/payment_sessions/{id}' do
    parameter name: 'x-spree-api-key', in: :header, type: :string, required: true
    parameter name: 'Authorization', in: :header, type: :string, required: false,
              description: 'Bearer token for authenticated customers'
    parameter name: :cart_id, in: :path, type: :string, required: true, description: 'Cart prefixed ID'
    parameter name: :id, in: :path, type: :string, required: true,
              description: 'Payment session ID'
    parameter name: 'x-spree-token', in: :header, type: :string, required: false,
              description: 'Order token for guest access'

    get 'Get payment session' do
      tags 'Carts'
      produces 'application/json'
      security [{ api_key: [], bearer_auth: [] }, { api_key: [], order_token: [] }]
      description "Returns a single payment session with its current status and provider data. #{owner_note}"

      sdk_example 'carts/payment-sessions-get'

      response '200', 'payment session found (guest via cart token)' do
        let!(:order) { create(:cart_with_line_items, store: store, customer: nil) }
        let(:'x-spree-api-key') { api_key.token }
        let(:'x-spree-token') { order.token }
        let(:id) { payment_session.to_param }

        schema '$ref' => '#/components/schemas/PaymentSession'

        run_test! do |response|
          expect(JSON.parse(response.body)['id']).to eq(payment_session.prefixed_id)
        end
      end

      response '200', 'payment session found' do
        let(:'x-spree-api-key') { api_key.token }
        let(:'Authorization') { "Bearer #{jwt_token}" }
        let(:id) { payment_session.to_param }

        schema '$ref' => '#/components/schemas/PaymentSession'

        run_test! do |response|
          data = JSON.parse(response.body)
          expect(data['id']).to eq(payment_session.prefixed_id)
          expect(data['status']).to eq('pending')
        end
      end

      response '401', "a customer's cart, with the cart token alone" do
        let(:'x-spree-api-key') { api_key.token }
        let(:'x-spree-token') { order.token }
        let(:id) { payment_session.to_param }

        schema '$ref' => '#/components/schemas/ErrorResponse'

        run_test!
      end

      response '404', 'payment session not found' do
        let(:'x-spree-api-key') { api_key.token }
        let(:'Authorization') { "Bearer #{jwt_token}" }
        let(:id) { 'invalid' }

        schema '$ref' => '#/components/schemas/ErrorResponse'
        run_test!
      end
    end

    patch 'Update payment session' do
      tags 'Carts'
      consumes 'application/json'
      produces 'application/json'
      security [{ api_key: [], bearer_auth: [] }, { api_key: [], order_token: [] }]
      description "Updates a payment session. Delegates to the payment gateway to sync changes with the provider. #{owner_note}"

      sdk_example 'carts/payment-sessions-update'

      request_body_for

      response '200', 'payment session updated (guest via cart token)' do
        let!(:order) { create(:cart_with_line_items, store: store, customer: nil) }
        let(:'x-spree-api-key') { api_key.token }
        let(:'x-spree-token') { order.token }
        let(:id) { payment_session.to_param }
        let(:body) { { amount: '50.00' } }

        schema '$ref' => '#/components/schemas/PaymentSession'

        run_test! do |response|
          expect(JSON.parse(response.body)['id']).to eq(payment_session.prefixed_id)
        end
      end

      response '401', "a customer's cart, with the cart token alone" do
        let(:'x-spree-api-key') { api_key.token }
        let(:'x-spree-token') { order.token }
        let(:id) { payment_session.to_param }
        let(:body) { { amount: '50.00' } }

        schema '$ref' => '#/components/schemas/ErrorResponse'

        run_test!
      end

      response '200', 'payment session updated' do
        let(:'x-spree-api-key') { api_key.token }
        let(:'Authorization') { "Bearer #{jwt_token}" }
        let(:id) { payment_session.to_param }
        let(:body) { { amount: '50.00' } }

        schema '$ref' => '#/components/schemas/PaymentSession'

        run_test! do |response|
          data = JSON.parse(response.body)
          expect(data['id']).to eq(payment_session.prefixed_id)
        end
      end
    end
  end

  path '/api/v3/store/carts/{cart_id}/payment_sessions/{id}/complete' do
    parameter name: 'x-spree-api-key', in: :header, type: :string, required: true
    parameter name: 'Authorization', in: :header, type: :string, required: false,
              description: 'Bearer token for authenticated customers'
    parameter name: :cart_id, in: :path, type: :string, required: true, description: 'Cart prefixed ID'
    parameter name: :id, in: :path, type: :string, required: true,
              description: 'Payment session ID'
    parameter name: 'x-spree-token', in: :header, type: :string, required: false,
              description: 'Order token for guest access'

    patch 'Complete payment session' do
      tags 'Carts'
      consumes 'application/json'
      produces 'application/json'
      security [{ api_key: [], bearer_auth: [] }, { api_key: [], order_token: [] }]
      description <<~DESC
        Completes a payment session by confirming the payment with the provider. This triggers payment capture/authorization
        and order completion. #{owner_note}
      DESC

      sdk_example 'carts/payment-sessions-complete'

      request_body_for
      parameter name: 'Idempotency-Key', in: :header, type: :string, required: false,
                description: 'Unique key for request idempotency.'

      response '200', 'payment session completed (guest via cart token)' do
        let!(:order) { create(:cart_with_line_items, store: store, customer: nil) }
        let(:'x-spree-api-key') { api_key.token }
        let(:'x-spree-token') { order.token }
        let(:id) { payment_session.to_param }
        let(:body) { { session_result: 'success' } }

        schema '$ref' => '#/components/schemas/PaymentSession'

        run_test! do |response|
          expect(JSON.parse(response.body)['status']).to eq('completed')
        end
      end

      response '401', "a customer's cart, with the cart token alone" do
        let(:'x-spree-api-key') { api_key.token }
        let(:'x-spree-token') { order.token }
        let(:id) { payment_session.to_param }
        let(:body) { { session_result: 'success' } }

        schema '$ref' => '#/components/schemas/ErrorResponse'

        run_test!
      end

      response '200', 'payment session completed' do
        let(:'x-spree-api-key') { api_key.token }
        let(:'Authorization') { "Bearer #{jwt_token}" }
        let(:id) { payment_session.to_param }
        let(:body) { { session_result: 'success' } }

        schema '$ref' => '#/components/schemas/PaymentSession'

        run_test! do |response|
          data = JSON.parse(response.body)
          expect(data['status']).to eq('completed')
        end
      end

      response '404', 'payment session not found' do
        let(:'x-spree-api-key') { api_key.token }
        let(:'Authorization') { "Bearer #{jwt_token}" }
        let(:id) { 'invalid' }
        let(:body) { { session_result: 'success' } }

        schema '$ref' => '#/components/schemas/ErrorResponse'
        run_test!
      end
    end
  end
end
