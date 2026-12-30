# frozen_string_literal: true

require 'swagger_helper'

RSpec.describe 'Admin Order Discount Codes API', type: :request, swagger_doc: 'api-reference/admin.yaml' do
  use_record_fixtures

  include_context 'API v3 Admin'

  let!(:order) do
    spree_orders(:draft).tap do |order|
      order.update!(number: 'R123456789', email: 'jane@example.com')
      order.line_items.first.update!(price: 50)
      order.recalculate_totals!
    end
  end
  let!(:promotion) do
    Spree::Promotion.create!(store: store, name: 'Save $5', code: 'save5', kind: :coupon_code, starts_at: 1.hour.ago).tap do |promotion|
      Spree::Promotion::Rules::ItemTotal.create!(
        promotion: promotion, preferred_operator_min: 'gte', preferred_operator_max: 'lte',
        preferred_amount_min: 30, preferred_amount_max: 130
      )
      Spree::Promotion::Actions::CreateItemAdjustments.create!(
        promotion: promotion, calculator: Spree::Calculator::FlatRate.new(preferred_amount: 5)
      )
    end
  end
  let(:Authorization) { "Bearer #{admin_jwt_token}" }
  let(:'x-spree-api-key') { secret_api_key.plaintext_token }

  path '/api/v3/admin/orders/{order_id}/discount_codes' do
    let(:order_id) { order.prefixed_id }

    post 'Apply a discount code' do
      tags 'Orders'
      consumes 'application/json'
      produces 'application/json'
      security [api_key: [], bearer_auth: []]
      description 'Applies a discount code to a draft order and returns the order. A real code the order does not yet qualify for is kept and applies once it does. ' \
                  'Completed orders refuse codes; change their discounts through manual discounts instead.'
      admin_scope :write, :orders

      admin_sdk_example 'orders/discount-codes-apply'

      parameter name: 'x-spree-api-key', in: :header, type: :string, required: true
      parameter name: :Authorization, in: :header, type: :string, required: true
      parameter name: :order_id, in: :path, type: :string, required: true, description: 'Order prefixed ID'
      request_body_for

      response '201', 'discount code applied' do
        let(:body) { { code: 'SAVE5' } }

        run_test! do |response|
          expect(JSON.parse(response.body)['coupon_code']).to eq('save5')
        end
      end

      response '422', 'unknown discount code' do
        let(:body) { { code: 'bogus' } }

        run_test!
      end
    end
  end
end
