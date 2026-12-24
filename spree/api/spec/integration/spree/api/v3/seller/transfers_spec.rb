# frozen_string_literal: true

require 'swagger_helper'

RSpec.describe 'Seller Transfers API', type: :request, swagger_doc: 'api-reference/seller.yaml' do
  use_record_fixtures

  include_context 'API v3 Seller'

  let(:seller_role) do
    Spree::Role.create!(name: 'Seller', resource: seller, permissions: %w[read_seller_earnings])
  end

  let(:order) { spree_orders(:placed).tap { |order| order.update!(seller: seller) } }
  let!(:transfer) do
    Spree::SellerTransfer.create!(
      currency: 'USD',
      kind: 'earning',
      provider: 'Spree::PayoutProvider::System',
      status: 'completed',
      seller: seller,
      order: order,
      amount: 42
    )
  end

  path '/api/v3/seller/transfers' do
    get 'List transfers' do
      tags 'Earnings'
      produces 'application/json'
      security [bearer_auth: []]
      description <<~DESC
        What this seller has earned, order by order. A transfer is written
        when an order is fulfilled — the sale less the marketplace's
        commission — and a refund writes a negative `refund_reversal` row
        against it rather than editing it.

        Read-only. Filter with `q[order_id_eq]` for one order's rows, or
        `q[payout_id_eq]` for the earnings one settlement covers.
      DESC

      seller_sdk_example 'transfers/list'

      parameter name: 'X-Spree-Seller-Id', in: :header, type: :string, required: true
      parameter name: :page, in: :query, type: :integer, required: false, description: 'Page number'
      parameter name: :limit, in: :query, type: :integer, required: false, description: 'Records per page (max 100)'
      filter_parameters_for

      response '200', 'transfers listed' do
        let(:Authorization) { "Bearer #{seller_jwt_token}" }
        let(:'X-Spree-Seller-Id') { seller.prefixed_id }

        schema type: :object,
               properties: {
                 data: { type: :array, items: { '$ref' => '#/components/schemas/Transfer' } },
                 meta: { '$ref' => '#/components/schemas/PaginationMeta' }
               },
               required: %w[data meta]

        run_test! do |response|
          data = JSON.parse(response.body)['data']
          expect(data.map { |row| row['id'] }).to eq([transfer.prefixed_id])
        end
      end
    end
  end

  path '/api/v3/seller/transfers/{id}' do
    parameter name: :id, in: :path, type: :string, required: true, description: 'Transfer prefixed ID'

    get 'Get a transfer' do
      tags 'Earnings'
      produces 'application/json'
      security [bearer_auth: []]
      description "One of this seller's transfers. Another seller's is not found, whatever id is sent."

      seller_sdk_example 'transfers/get'

      parameter name: 'X-Spree-Seller-Id', in: :header, type: :string, required: true

      response '200', 'transfer found' do
        let(:Authorization) { "Bearer #{seller_jwt_token}" }
        let(:'X-Spree-Seller-Id') { seller.prefixed_id }
        let(:id) { transfer.prefixed_id }

        schema '$ref' => '#/components/schemas/Transfer'

        run_test! do |response|
          expect(JSON.parse(response.body)['order_number']).to eq(order.number)
        end
      end

      response '404', 'transfer not found' do
        let(:Authorization) { "Bearer #{seller_jwt_token}" }
        let(:'X-Spree-Seller-Id') { seller.prefixed_id }
        let(:id) { 'vtr_nonexistent' }

        schema '$ref' => '#/components/schemas/ErrorResponse'

        run_test!
      end
    end
  end
end
