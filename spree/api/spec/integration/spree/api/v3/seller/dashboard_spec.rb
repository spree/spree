# frozen_string_literal: true

require 'swagger_helper'

RSpec.describe 'Seller Dashboard API', type: :request, swagger_doc: 'api-reference/seller.yaml' do
  use_record_fixtures

  include_context 'API v3 Seller'

  let(:seller_role) do
    Spree::Role.create!(name: 'Seller', resource: seller, permissions: %w[read_dashboard read_orders])
  end
  let(:Authorization) { "Bearer #{seller_jwt_token}" }
  let(:'X-Spree-Seller-Id') { seller.prefixed_id }

  before { spree_orders(:placed).update!(seller: seller, completed_at: Time.utc(2026, 1, 2, 12), fulfillment_status: 'unfulfilled') }

  path '/api/v3/seller/dashboard/sales' do
    get 'Get sales figures' do
      tags 'Dashboard'
      produces 'application/json'
      security [bearer_auth: []]
      description <<~DESC
        How this seller's sales went in a period: total sales, orders, average
        order value, units sold and customers, in total and for each day, each
        beside the same figure for the period before.

        Counted on the day an order was placed, in the store's time zone, and
        net of refunds. Canceled orders are left out. Money is reported in one
        currency and never converted.
      DESC

      seller_sdk_example 'dashboard/sales'

      parameter name: 'X-Spree-Seller-Id', in: :header, type: :string, required: true
      parameter name: :since, in: :query, type: :string, required: false,
                description: 'First day of the period, as an ISO 8601 date. Defaults to 30 days ago.'
      parameter name: :until, in: :query, type: :string, required: false,
                description: 'Last day of the period, as an ISO 8601 date. Defaults to today.'
      parameter name: :currency, in: :query, type: :string, required: false,
                description: "A currency the store sells in. Defaults to the store's own."

      let(:since) { '2026-01-01' }
      let(:until) { '2026-01-03' }

      response '200', 'sales figures' do
        schema '$ref' => '#/components/schemas/ReportingResult'

        run_test! do |response|
          expect(JSON.parse(response.body)['totals']['orders']['value']).to eq(1)
        end
      end

      response '422', 'a period that cannot be read' do
        let(:since) { 'last week' }

        schema '$ref' => '#/components/schemas/ErrorResponse'

        run_test!
      end
    end
  end

  path '/api/v3/seller/dashboard/counters' do
    get 'List what needs attention' do
      tags 'Dashboard'
      produces 'application/json'
      security [bearer_auth: []]
      description <<~DESC
        How many of this seller's records are waiting on them right now: orders
        to ship, paid orders with no invoice yet, and open returns, exchanges
        and claims. Each names the list filter that shows exactly those
        records.
      DESC

      seller_sdk_example 'dashboard/counters'

      parameter name: 'X-Spree-Seller-Id', in: :header, type: :string, required: true

      response '200', 'counts listed' do
        schema type: :object,
               properties: {
                 counters: { type: :array, items: { '$ref' => '#/components/schemas/DashboardCounter' } }
               },
               required: %w[counters]

        run_test! do |response|
          expect(JSON.parse(response.body)['counters'].first).to include('key' => 'orders_to_fulfill', 'value' => 1)
        end
      end
    end
  end
end
