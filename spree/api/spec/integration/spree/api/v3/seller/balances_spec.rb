# frozen_string_literal: true

require 'swagger_helper'

RSpec.describe 'Seller Balances API', type: :request, swagger_doc: 'api-reference/seller.yaml' do
  use_record_fixtures

  include_context 'API v3 Seller'

  let(:seller_role) do
    Spree::Role.create!(name: 'Seller', resource: seller, permissions: %w[read_seller_earnings])
  end

  before do
    Spree::SellerTransfer.create!(
      currency: 'USD',
      kind: 'earning',
      provider: 'Spree::PayoutProvider::System',
      status: 'completed',
      seller: seller,
      amount: 25,
      order: spree_orders(:placed).tap { |order| order.update!(seller: seller) }
    )
    # A settlement claims the earnings it covers; one claiming none is not
    # something the sweep can produce, and it is the claim that debits.
    settled = Spree::SellerPayout.create!(
      currency: 'USD',
      provider: 'Spree::PayoutProvider::System',
      status: 'completed',
      seller: seller,
      amount: 15
    )
    Spree::SellerTransfer.create!(
      currency: 'USD',
      kind: 'earning',
      provider: 'Spree::PayoutProvider::System',
      status: 'completed',
      seller: seller,
      amount: 15,
      payout: settled,
      order: spree_orders(:other_placed).tap { |order| order.update!(seller: seller) }
    )
  end

  path '/api/v3/seller/balances' do
    get 'List balances' do
      tags 'Earnings'
      produces 'application/json'
      security [bearer_auth: []]
      description <<~DESC
        Where this seller stands with the marketplace, one row per currency
        they have earned or been paid in: what they have earned (settled
        transfers, refund reversals included), what has reached them, what the
        marketplace still owes, and earnings the payout provider has not yet
        confirmed.

        Computed from the ledger rather than stored, so the rows carry no id
        and there is nothing to page.
      DESC

      seller_sdk_example 'balances/list'

      parameter name: 'X-Spree-Seller-Id', in: :header, type: :string, required: true

      response '200', 'balances listed' do
        let(:Authorization) { "Bearer #{seller_jwt_token}" }
        let(:'X-Spree-Seller-Id') { seller.prefixed_id }

        schema type: :object,
               properties: {
                 data: { type: :array, items: { '$ref' => '#/components/schemas/Balance' } }
               },
               required: %w[data]

        run_test! do |response|
          data = JSON.parse(response.body)['data']
          expect(data.first).to include('currency' => 'USD', 'balance' => '25.00')
        end
      end
    end
  end
end
