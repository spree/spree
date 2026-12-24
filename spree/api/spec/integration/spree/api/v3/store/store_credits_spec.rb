# frozen_string_literal: true

require 'swagger_helper'

RSpec.describe 'Cart Store Credits API', type: :request, swagger_doc: 'api-reference/store.yaml' do
  use_record_fixtures

  include_context 'API v3 Store'

  let!(:order) { spree_carts(:filled).tap { |cart| cart.update!(customer: user) } }
  let(:cart_id) { order.prefixed_id }

  path '/api/v3/store/carts/{cart_id}/store_credits' do
    post 'Apply store credit' do
      tags 'Carts'
      consumes 'application/json'
      produces 'application/json'
      security [api_key: [], bearer_auth: []]
      description 'Applies store credit to the cart during checkout. Signed-in customers only: the cart token is not accepted.'

      sdk_example 'carts/store-credits-apply'

      parameter name: 'x-spree-api-key', in: :header, type: :string, required: true
      parameter name: 'Authorization', in: :header, type: :string, required: true
      parameter name: :cart_id, in: :path, type: :string, required: true, description: 'Cart prefixed ID (e.g., cart_abc123)'
      parameter name: 'Idempotency-Key', in: :header, type: :string, required: false,
                description: 'Unique key for request idempotency.'
      request_body_for

      response '200', 'store credit applied' do
        let(:store_credit_payment_method) do
          Spree::PaymentMethod::StoreCredit.create!(
            name: 'Store Credit',
            auto_capture: true
          )
        end
        let(:store_credit) do
          Spree::StoreCredit.create!(
            currency: 'USD',
            created_by: spree_admin_users(:admin),
            customer: user,
            store: store,
            amount: 50
          )
        end
        let(:'x-spree-api-key') { api_key.token }
        let(:'Authorization') { "Bearer #{jwt_token}" }
        let(:body) { { amount: '10.00' } }

        before do
          store_credit_payment_method
          store_credit
        end

        schema '$ref' => '#/components/schemas/Cart'

        run_test!
      end

      response '422', 'no store credit available' do
        let(:'x-spree-api-key') { api_key.token }
        let(:'Authorization') { "Bearer #{jwt_token}" }
        let(:body) { {} }

        schema '$ref' => '#/components/schemas/ErrorResponse'

        run_test!
      end
    end

    delete 'Remove store credit' do
      tags 'Carts'
      produces 'application/json'
      security [api_key: [], bearer_auth: []]
      description 'Removes store credit from the cart. Signed-in customers only: the cart token is not accepted.'

      sdk_example 'carts/store-credits-remove'

      parameter name: 'x-spree-api-key', in: :header, type: :string, required: true
      parameter name: 'Authorization', in: :header, type: :string, required: true
      parameter name: :cart_id, in: :path, type: :string, required: true, description: 'Cart prefixed ID'

      response '200', 'store credit removed' do
        let(:'x-spree-api-key') { api_key.token }
        let(:'Authorization') { "Bearer #{jwt_token}" }

        schema '$ref' => '#/components/schemas/Cart'

        run_test!
      end
    end
  end
end
