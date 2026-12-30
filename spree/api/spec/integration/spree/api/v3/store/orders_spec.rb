# frozen_string_literal: true

require 'swagger_helper'

RSpec.describe 'Orders API', type: :request, swagger_doc: 'api-reference/store.yaml' do
  use_record_fixtures

  # The return rules core registers at boot, which an earlier spec clearing
  # the hook registry may have removed: the example then shows what a real
  # store answers for units that have not shipped.
  before do
    %w[Spree::Returns::EligibilityValidator Spree::Returns::DigitalContentValidator Spree::Returns::ReturnableValidator].each do |validator|
      Spree.hooks.register('returns.create.validate', validator)
    end
  end

  include_context 'API v3 Store'

  let(:placed_order) do
    spree_products(:placed_goods).update!(name: 'Denim Shirt', slug: 'denim-shirt')
    spree_orders(:placed).tap { |order| order.update!(number: 'R123456789', customer: user) }
  end

  path '/api/v3/store/orders/{id}' do
    get 'Get an order' do
      tags 'Orders'
      produces 'application/json'
      security [{ api_key: [], bearer_auth: [] }, { api_key: [], order_token: [] }]
      description <<~DESCRIPTION
        Returns a completed purchase. Accessible via JWT (authenticated users) or order token header (guests).

        Resolves three kinds of id: the order's own (`or_…`), the id of the cart it was placed from, and the
        id of an order group (`ogrp_…`). The cart's id is the handle a storefront keeps through checkout, so
        a confirmation page can ask what its cart became without having learned a new one.

        A checkout that reached several sellers divided into one order per seller, and the cart moved up to
        the group holding them — so that handle, and the group's own id, answer with the **order group**,
        with the per-seller orders nested inside it. Every other lookup answers with an **order**. The two
        are told apart by the id prefix (`ogrp_` vs `or_`), or by the presence of `orders`.
      DESCRIPTION

      sdk_example 'orders/get'

      parameter name: 'x-spree-api-key', in: :header, type: :string, required: true
      parameter name: 'Authorization', in: :header, type: :string, required: false,
                description: 'Bearer token for authenticated customers'
      parameter name: :id, in: :path, type: :string, required: true,
                description: 'Prefixed ID of the order, of the cart it was placed from, or of its order group'
      parameter name: 'x-spree-token', in: :header, type: :string, required: false,
                description: 'Order token for guest access'
      parameter name: :expand, in: :query, type: :string, required: false,
                description: 'Comma-separated associations to expand (items, fulfillments, payments, discounts, billing_address, shipping_address, gift_card). Use "none" to skip associations.'
      parameter name: :fields, in: :query, type: :string, required: false,
                description: 'Comma-separated list of fields to include (e.g., total,amount_due,item_count). id is always included.'

      response '200', 'order group found', document: false do
        let(:'x-spree-api-key') { api_key.token }
        let(:Authorization) { "Bearer #{jwt_token}" }
        let(:id) do
          Spree::OrderGroup.create!(
            store: store, cart: Spree::Cart.create!(store: store, customer: user, currency: 'USD'),
            customer: user, currency: 'USD', email: user.email
          ).tap { |group| placed_order.update_columns(order_group_id: group.id) }.prefixed_id
        end

        schema oneOf: [{ '$ref' => '#/components/schemas/Order' }, { '$ref' => '#/components/schemas/OrderGroup' }]

        run_test! do |response|
          expect(JSON.parse(response.body)['orders'].pluck('id')).to eq([placed_order.prefixed_id])
        end
      end

      response '200', 'order found (authenticated)' do
        let(:completed_order) { placed_order }
        let(:'x-spree-api-key') { api_key.token }
        let(:'Authorization') { "Bearer #{jwt_token}" }
        let(:id) { completed_order.to_param }

        before do
          Spree::Fee.create!(order: completed_order, amount: 12, label: 'Import duty', kind: 'duty')
          completed_order.reload.recalculate_totals!
        end

        schema oneOf: [{ '$ref' => '#/components/schemas/Order' }, { '$ref' => '#/components/schemas/OrderGroup' }]

        run_test! do |response|
          data = JSON.parse(response.body)
          expect(data['id']).to start_with('or_')
          expect(data['number']).to eq(completed_order.number)
          expect(data['fees'].map { |fee| fee['kind'] }).to eq(['duty'])
          expect(data['fee_total']).to eq('12.00')
          expect(data['completed_at']).to be_present
          expect(data).not_to have_key('token')
          expect(data).not_to have_key('checkout_steps')
          expect(data).not_to have_key('state_lock_version')
          # The order page is where a customer decides to send something back.
          expect(data['returns_eligibility']).to include('eligible' => be_in([true, false]))
        end
      end

      response '200', 'order found (guest via order token)' do
        let(:guest_order) { placed_order.tap { |order| order.update!(customer: nil, email: 'guest@example.com') } }
        let(:'x-spree-api-key') { api_key.token }
        let(:id) { guest_order.to_param }
        let(:'x-spree-token') { guest_order.token }

        before do
          Spree::Fee.create!(order: guest_order, amount: 12, label: 'Import duty', kind: 'duty')
          guest_order.reload.recalculate_totals!
        end

        schema oneOf: [{ '$ref' => '#/components/schemas/Order' }, { '$ref' => '#/components/schemas/OrderGroup' }]

        run_test! do |response|
          data = JSON.parse(response.body)
          expect(data['id']).to start_with('or_')
          expect(data['number']).to eq(guest_order.number)
        end
      end

      response '404', 'order not found' do
        let(:'x-spree-api-key') { api_key.token }
        let(:'Authorization') { "Bearer #{jwt_token}" }
        let(:id) { 'or_nonexistent' }

        schema '$ref' => '#/components/schemas/ErrorResponse'

        run_test!
      end

      response '404', 'incomplete order not accessible' do
        let(:incomplete_order) { spree_orders(:draft).tap { |order| order.update!(customer: user) } }
        let(:'x-spree-api-key') { api_key.token }
        let(:'Authorization') { "Bearer #{jwt_token}" }
        let(:id) { incomplete_order.to_param }

        schema '$ref' => '#/components/schemas/ErrorResponse'

        run_test!
      end
    end
  end

  path '/api/v3/store/orders/{order_id}/tax_identifier' do
    parameter name: :order_id, in: :path, type: :string, required: true, description: 'Order prefixed ID'

    get "Get the order's tax identifier" do
      tags 'Orders'
      produces 'application/json'
      security [{ api_key: [], bearer_auth: [] }, { api_key: [], order_token: [] }]
      description <<~DESC
        The tax registration the order was taxed against, as it stood when the order was placed. Read-only.
        Accessible via JWT or the order token header for guests. Returns 404 when the order has none.
      DESC

      parameter name: 'x-spree-api-key', in: :header, type: :string, required: true
      parameter name: 'Authorization', in: :header, type: :string, required: false,
                description: 'Bearer token for authenticated customers'
      parameter name: 'x-spree-token', in: :header, type: :string, required: false,
                description: 'Order token for guest access'

      response '200', 'tax identifier found (guest via order token)' do
        let(:order) { placed_order.tap { |order| order.update!(customer: nil, email: 'guest@example.com') } }
        let(:'x-spree-api-key') { api_key.token }
        let(:'x-spree-token') { order.token }
        let(:order_id) { order.prefixed_id }

        before { Spree::TaxIdentifier.create!(owner: order, kind: 'eu_vat', source: 'customer', value: TaxIdentifierValidatorHelpers.eu_vat_number(5)) }

        run_test! do |response|
          expect(JSON.parse(response.body)['value']).to eq(TaxIdentifierValidatorHelpers.eu_vat_number(5))
        end
      end

      response '200', 'tax identifier found' do
        let(:order) { placed_order }
        let(:'x-spree-api-key') { api_key.token }
        let(:Authorization) { "Bearer #{jwt_token}" }
        let(:order_id) { order.prefixed_id }

        before { Spree::TaxIdentifier.create!(owner: order, kind: 'eu_vat', source: 'customer', value: TaxIdentifierValidatorHelpers.eu_vat_number(5)) }

        run_test! do |response|
          expect(JSON.parse(response.body)['value']).to eq(TaxIdentifierValidatorHelpers.eu_vat_number(5))
        end
      end
    end
  end
end
