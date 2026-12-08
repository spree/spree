# frozen_string_literal: true

require 'swagger_helper'

RSpec.describe 'Cart Discount Codes API', type: :request, swagger_doc: 'api-reference/store.yaml' do
  include_context 'API v3 Store'

  let!(:order) { create(:cart_with_line_items, store: store, customer: user) }
  let(:cart_id) { order.prefixed_id }

  path '/api/v3/store/carts/{cart_id}/discount_codes' do
    post 'Apply discount code' do
      tags 'Carts'
      consumes 'application/json'
      produces 'application/json'
      security [{ api_key: [], bearer_auth: [] }, { api_key: [], order_token: [] }]
      description <<~DESC
        Applies a promotion discount code to the cart. The code is matched case-insensitively.

        For gift cards, use the dedicated `POST /carts/{cart_id}/gift_cards` endpoint instead.
      DESC

      sdk_example 'carts/discount-codes-apply'

      parameter name: 'x-spree-api-key', in: :header, type: :string, required: true
      parameter name: 'Authorization', in: :header, type: :string, required: false,
                description: 'Bearer token for authenticated customers'
      parameter name: 'x-spree-token', in: :header, type: :string, required: false,
                description: 'Order token for guest access'
      parameter name: :cart_id, in: :path, type: :string, required: true, description: 'Cart prefixed ID (e.g., cart_abc123)'
      parameter name: 'Idempotency-Key', in: :header, type: :string, required: false,
                description: 'Unique key for request idempotency.'
      request_body_for

      response '201', 'discount code applied (guest via cart token)' do
        let!(:order) { create(:cart_with_line_items, store: store, customer: nil) }
        let!(:promotion) { create(:promotion_with_item_adjustment, code: 'SAVE10') }
        let(:'x-spree-api-key') { api_key.token }
        let(:'x-spree-token') { order.token }
        let(:body) { { code: 'SAVE10' } }

        schema '$ref' => '#/components/schemas/Cart'

        run_test! do |response|
          expect(JSON.parse(response.body)['number']).to eq(order.number)
        end
      end

      response '201', 'discount code applied' do
        let!(:promotion) { create(:promotion_with_item_adjustment, code: 'SAVE10') }
        let(:'x-spree-api-key') { api_key.token }
        let(:'Authorization') { "Bearer #{jwt_token}" }
        let(:body) { { code: 'SAVE10' } }

        schema '$ref' => '#/components/schemas/Cart'

        run_test! do |response|
          data = JSON.parse(response.body)
          expect(data['id']).to start_with('cart_')
          expect(data['number']).to eq(order.number)
        end
      end

      response '422', 'invalid discount code' do
        let(:'x-spree-api-key') { api_key.token }
        let(:'Authorization') { "Bearer #{jwt_token}" }
        let(:body) { { code: 'NONEXISTENT' } }

        schema '$ref' => '#/components/schemas/ErrorResponse'

        run_test! do |response|
          data = JSON.parse(response.body)
          expect(data['error']).to be_present
        end
      end

      response '201', 'real code kept pending with eligibility warning' do
        let!(:promotion) do
          create(:promotion_with_item_total_rule, :with_line_item_adjustment,
                 code: 'BIG50', kind: :coupon_code, store: store,
                 item_total_threshold_amount: 1_000_000, adjustment_rate: 50)
        end
        let(:'x-spree-api-key') { api_key.token }
        let(:'Authorization') { "Bearer #{jwt_token}" }
        let(:body) { { code: 'BIG50' } }

        schema '$ref' => '#/components/schemas/Cart'

        run_test! do |response|
          data = JSON.parse(response.body)
          expect(data['coupon_code']).to eq('big50')
          expect(data['discount_total']).to eq('0.00')
          warning = data['warnings'].sole
          expect(warning['code']).to eq('coupon_code_not_eligible')
          expect(warning['message']).to be_present
        end
      end
    end
  end

  path '/api/v3/store/carts/{cart_id}/discount_codes/{id}' do
    delete 'Remove discount code' do
      tags 'Carts'
      produces 'application/json'
      security [{ api_key: [], bearer_auth: [] }, { api_key: [], order_token: [] }]
      description 'Removes a previously applied discount code from the cart. The ID is the discount code string itself.'

      sdk_example 'carts/discount-codes-remove'

      parameter name: 'x-spree-api-key', in: :header, type: :string, required: true
      parameter name: 'Authorization', in: :header, type: :string, required: false,
                description: 'Bearer token for authenticated customers'
      parameter name: :cart_id, in: :path, type: :string, required: true, description: 'Cart prefixed ID'
      parameter name: :id, in: :path, type: :string, required: true,
                description: 'The discount code string to remove (e.g., SAVE10)'
      parameter name: 'x-spree-token', in: :header, type: :string, required: false,
                description: 'Order token for guest access'

      response '200', 'discount code removed (guest via cart token)' do
        let!(:order) { create(:cart_with_line_items, store: store, customer: nil) }
        let!(:promotion) { create(:promotion_with_item_adjustment, code: 'REMOVE10') }
        let(:'x-spree-api-key') { api_key.token }
        let(:'x-spree-token') { order.token }
        let(:id) do
          order.coupon_code = 'REMOVE10'
          Spree::PromotionHandler::Coupon.new(order).apply
          'REMOVE10'
        end

        schema '$ref' => '#/components/schemas/Cart'

        run_test! do |response|
          expect(JSON.parse(response.body)['number']).to eq(order.number)
        end
      end

      response '200', 'discount code removed' do
        let!(:promotion) { create(:promotion_with_item_adjustment, code: 'REMOVE10') }
        let(:'x-spree-api-key') { api_key.token }
        let(:'Authorization') { "Bearer #{jwt_token}" }
        let(:id) do
          order.coupon_code = 'REMOVE10'
          Spree::PromotionHandler::Coupon.new(order).apply
          'REMOVE10'
        end

        schema '$ref' => '#/components/schemas/Cart'

        run_test! do |response|
          data = JSON.parse(response.body)
          expect(data['id']).to start_with('cart_')
          expect(data['number']).to eq(order.number)
        end
      end

      response '422', 'discount code not found on cart' do
        let(:'x-spree-api-key') { api_key.token }
        let(:'Authorization') { "Bearer #{jwt_token}" }
        let(:id) { 'NONEXISTENT' }

        schema '$ref' => '#/components/schemas/ErrorResponse'

        run_test!
      end
    end
  end
end
