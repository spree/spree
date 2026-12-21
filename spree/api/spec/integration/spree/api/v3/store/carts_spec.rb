# frozen_string_literal: true

require 'swagger_helper'

RSpec.describe 'Carts API', type: :request, swagger_doc: 'api-reference/store.yaml' do
  include_context 'API v3 Store'

  let(:user) { create(:user_with_addresses) }

  path '/api/v3/store/carts' do
    get 'List active carts' do
      tags 'Carts'
      produces 'application/json'
      security [api_key: [], bearer_auth: []]
      description 'Returns all active (incomplete) carts for the authenticated user.'

      sdk_example 'carts/list'

      parameter name: 'x-spree-api-key', in: :header, type: :string, required: true
      parameter name: 'Authorization', in: :header, type: :string, required: true
      parameter name: :page, in: :query, type: :integer, required: false, description: 'Page number (default: 1)'
      parameter name: :limit, in: :query, type: :integer, required: false, description: 'Number of results per page (default: 25, max: 100)'
      parameter name: :sort, in: :query, type: :string, required: false,
                description: 'Sort order. Prefix with - for descending. Values: created_at, -created_at, updated_at, -updated_at'
      filter_parameters_for
      parameter name: :expand, in: :query, type: :string, required: false,
                description: 'Comma-separated associations to expand (items, fulfillments, payments, discounts, billing_address, shipping_address, gift_card, payment_methods). Use "none" to skip associations.'
      parameter name: :fields, in: :query, type: :string, required: false,
                description: 'Comma-separated list of fields to include (e.g., total,amount_due,item_count). id is always included.'

      response '200', 'carts listed' do
        let!(:cart1) { create(:cart_with_line_items, store: store, customer: user) }
        let!(:cart2) { create(:cart_with_line_items, store: store, customer: user) }
        let!(:completed_order) { create(:completed_order_with_totals, store: store, customer: user) }
        let!(:other_user_cart) { create(:cart_with_line_items, store: store, customer: create(:user)) }
        let(:'x-spree-api-key') { api_key.token }
        let(:'Authorization') { "Bearer #{jwt_token}" }

        run_test! do |response|
          data = JSON.parse(response.body)
          ids = data['data'].map { |c| c['id'] }
          expect(ids).to all(start_with('cart_'))
          expect(ids.size).to eq(2)
          expect(data['meta']['count']).to eq(2)
        end
      end

      response '401', 'unauthorized' do
        let(:'x-spree-api-key') { api_key.token }
        let(:'Authorization') { '' }

        schema '$ref' => '#/components/schemas/ErrorResponse'

        run_test!
      end
    end

    post 'Create a new cart' do
      tags 'Carts'
      consumes 'application/json'
      produces 'application/json'
      security [api_key: []]
      description <<~DESC
        Creates a new shopping cart. Can be created by guests or authenticated customers.
        Returns a `token` that must be used for guest access to the cart.
      DESC

      sdk_example 'carts/create'

      parameter name: 'x-spree-api-key', in: :header, type: :string, required: true
      parameter name: 'Authorization', in: :header, type: :string, required: false,
                description: 'Bearer JWT token (optional - for authenticated customers)'
      request_body_for(required: false)
      parameter name: 'Idempotency-Key', in: :header, type: :string, required: false,
                description: 'Unique key for request idempotency.'

      response '201', 'cart created' do
        let(:'x-spree-api-key') { api_key.token }

        schema '$ref' => '#/components/schemas/Cart'

        run_test! do |response|
          data = JSON.parse(response.body)
          expect(data['id']).to start_with('cart_')
          expect(data['number']).to be_present
          expect(data['current_step']).to eq('address')
          expect(data['token']).to be_present
        end
      end
    end
  end

  path '/api/v3/store/carts/{id}' do
    get 'Get a cart' do
      tags 'Carts'
      produces 'application/json'
      security [{ api_key: [], bearer_auth: [] }, { api_key: [], order_token: [] }]
      description <<~DESC
        Returns a shopping cart by prefixed ID.
        Authorize via x-spree-token header (guest) or JWT Bearer token (authenticated user).
      DESC

      sdk_example 'carts/get'

      parameter name: 'x-spree-api-key', in: :header, type: :string, required: true
      parameter name: 'Authorization', in: :header, type: :string, required: false
      parameter name: 'x-spree-token', in: :header, type: :string, required: false
      parameter name: :id, in: :path, type: :string, required: true, description: 'Cart prefixed ID (e.g., cart_abc123)'
      parameter name: :expand, in: :query, type: :string, required: false,
                description: 'Comma-separated associations to expand (items, fulfillments, payments, discounts, billing_address, shipping_address, gift_card, payment_methods). Use "none" to skip associations.'
      parameter name: :fields, in: :query, type: :string, required: false,
                description: 'Comma-separated list of fields to include (e.g., total,amount_due,item_count). id is always included.'

      response '200', 'cart found' do
        let(:cart) { create(:cart_with_line_items, store: store) }
        let(:'x-spree-api-key') { api_key.token }
        let(:'x-spree-token') { cart.token }
        let(:id) { cart.prefixed_id }

        before do
          create(:fee, cart: cart, order: nil, amount: 5, label: 'Gift wrapping', kind: 'gift_wrap')
          create(:fee, cart: cart, order: nil, amount: 12, label: 'Import duty', kind: 'duty')
          cart.reload.recalculate_totals!
        end

        schema '$ref' => '#/components/schemas/Cart'

        run_test! do |response|
          data = JSON.parse(response.body)
          expect(data['id']).to start_with('cart_')
          expect(data['number']).to eq(cart.number)
          expect(data['warnings']).to eq([])
          expect(data['fees'].map { |fee| fee['kind'] }).to contain_exactly('gift_wrap', 'duty')
          expect(data['fee_total']).to eq('17.00')
        end
      end

      response '200', 'cart with out-of-stock item removed (warnings returned)' do
        let(:cart) { create(:cart_with_line_items, store: store) }
        let(:'x-spree-api-key') { api_key.token }
        let(:'x-spree-token') { cart.token }
        let(:id) { cart.prefixed_id }

        before do
          create(:fee, cart: cart, order: nil, amount: 5, label: 'Gift wrapping', kind: 'gift_wrap')
          create(:fee, cart: cart, order: nil, amount: 12, label: 'Import duty', kind: 'duty')
          cart.reload.recalculate_totals!
          cart.products.first.stock_levels.update_all(count_on_hand: 0, backorderable: false)
        end

        run_test! do |response|
          data = JSON.parse(response.body)
          expect(data['warnings']).to be_an(Array)
          expect(data['warnings'].length).to eq(1)
          expect(data['warnings'].first['code']).to eq('line_item_removed')
          expect(data['warnings'].first['message']).to be_present
          expect(data['warnings'].first['variant_id']).to be_present
        end
      end

      response '404', 'cart not found' do
        let(:'x-spree-api-key') { api_key.token }
        let(:id) { 'cart_nonexistent' }

        schema '$ref' => '#/components/schemas/ErrorResponse'

        run_test!
      end
    end

    patch 'Update a cart' do
      tags 'Carts'
      consumes 'application/json'
      produces 'application/json'
      security [{ api_key: [], bearer_auth: [] }, { api_key: [], order_token: [] }]
      description <<~DESC
        Updates cart info (email, addresses, customer note). When addresses change, the order state is reverted to address to ensure shipments are recalculated.
        Authorize via x-spree-token header (guest) or JWT Bearer token (authenticated user). On a cart that belongs to a customer,
        writing an address needs that customer's JWT: the address is saved to their address book.
      DESC

      sdk_example 'carts/update'

      parameter name: 'x-spree-api-key', in: :header, type: :string, required: true
      parameter name: 'Authorization', in: :header, type: :string, required: false
      parameter name: 'x-spree-token', in: :header, type: :string, required: false
      parameter name: 'Idempotency-Key', in: :header, type: :string, required: false
      parameter name: :id, in: :path, type: :string, required: true, description: 'Cart prefixed ID'
      request_body_for

      response '200', 'cart updated (guest via cart token)' do
        let!(:order) { create(:cart_with_line_items, store: store, customer: nil) }
        let(:'x-spree-api-key') { api_key.token }
        let(:'x-spree-token') { order.token }
        let(:id) { order.prefixed_id }
        let(:body) { { customer_note: 'Leave at door' } }

        schema '$ref' => '#/components/schemas/Cart'

        run_test! do |response|
          expect(JSON.parse(response.body)['customer_note']).to eq('Leave at door')
        end
      end

      response '200', 'cart updated' do
        let!(:order) { create(:cart_with_line_items, store: store, customer: user) }
        let(:'x-spree-api-key') { api_key.token }
        let(:'Authorization') { "Bearer #{jwt_token}" }
        let(:id) { order.prefixed_id }
        let(:body) { { customer_note: 'Leave at door' } }

        schema '$ref' => '#/components/schemas/Cart'

        run_test! do |response|
          data = JSON.parse(response.body)
          expect(data['id']).to start_with('cart_')
          expect(data['customer_note']).to eq('Leave at door')
        end
      end
    end

    delete 'Delete a cart' do
      tags 'Carts'
      produces 'application/json'
      security [{ api_key: [], bearer_auth: [] }, { api_key: [], order_token: [] }]
      description 'Deletes/abandons the cart. Authorize via x-spree-token header (guest) or JWT Bearer token (authenticated user).'

      sdk_example 'carts/delete'

      parameter name: 'x-spree-api-key', in: :header, type: :string, required: true
      parameter name: 'Authorization', in: :header, type: :string, required: false
      parameter name: 'x-spree-token', in: :header, type: :string, required: false
      parameter name: :id, in: :path, type: :string, required: true, description: 'Cart prefixed ID'

      response '204', 'cart deleted (guest via cart token)' do
        let!(:cart) { create(:cart_with_line_items, store: store, customer: nil) }
        let(:'x-spree-api-key') { api_key.token }
        let(:'x-spree-token') { cart.token }
        let(:id) { cart.prefixed_id }

        run_test!
      end

      response '204', 'cart deleted' do
        let!(:cart) { create(:cart_with_line_items, store: store, customer: user) }
        let(:'x-spree-api-key') { api_key.token }
        let(:'Authorization') { "Bearer #{jwt_token}" }
        let(:id) { cart.prefixed_id }

        run_test!
      end
    end
  end

  path '/api/v3/store/carts/{id}/associate' do
    patch 'Associate guest cart with authenticated user' do
      tags 'Carts'
      produces 'application/json'
      security [api_key: [], bearer_auth: [], order_token: []]
      description <<~DESC
        Associates a guest cart with the currently authenticated user.
        Requires JWT authentication and possession of the cart's token
        (x-spree-token) — the token authorizes claiming the cart.
      DESC

      sdk_example 'carts/associate'

      parameter name: 'x-spree-api-key', in: :header, type: :string, required: true
      parameter name: 'Authorization', in: :header, type: :string, required: true
      parameter name: 'x-spree-token', in: :header, type: :string, required: true, description: 'Cart token'
      parameter name: :id, in: :path, type: :string, required: true, description: 'Cart prefixed ID'

      response '200', 'cart associated successfully' do
        let(:guest_cart) { create(:cart_with_line_items, store: store, customer: nil) }
        let(:'x-spree-api-key') { api_key.token }
        let(:'Authorization') { "Bearer #{jwt_token}" }
        let(:'x-spree-token') { guest_cart.token }
        let(:id) { guest_cart.prefixed_id }

        schema '$ref' => '#/components/schemas/Cart'

        run_test! do |response|
          data = JSON.parse(response.body)
          expect(data['id']).to start_with('cart_')
          expect(guest_cart.reload.customer).to eq(user)
        end
      end

      response '401', 'unauthorized - JWT required' do
        let(:guest_cart) { create(:cart_with_line_items, store: store, customer: nil) }
        let(:'x-spree-api-key') { api_key.token }
        let(:'Authorization') { '' }
        let(:'x-spree-token') { guest_cart.token }
        let(:id) { guest_cart.prefixed_id }

        schema '$ref' => '#/components/schemas/ErrorResponse'

        run_test!
      end

      response '403', 'forbidden - cart token missing or does not match' do
        let(:guest_cart) { create(:cart_with_line_items, store: store, customer: nil) }
        let(:'x-spree-api-key') { api_key.token }
        let(:'Authorization') { "Bearer #{jwt_token}" }
        let(:'x-spree-token') { 'does-not-match' }
        let(:id) { guest_cart.prefixed_id }

        schema '$ref' => '#/components/schemas/ErrorResponse'

        run_test!
      end
    end
  end

  path '/api/v3/store/carts/{cart_id}/token' do
    patch 'Replace the cart token' do
      tags 'Carts'
      produces 'application/json'
      security [api_key: []]
      description <<~DESC
        Replaces a guest cart's token and returns the cart with the new one. Call it when a buyer
        takes over a cart someone else built, such as when they continue from a shopping agent's
        checkout link: whoever holds the old token loses access to the cart and to the order it
        becomes. Requires the current token (x-spree-token).

        Send an Idempotency-Key to make the call safe to retry: if the answer is lost, the same
        request with the same key, publishable key and old token returns the same new token for
        24 hours. Without that key, the old token is refused once it has been replaced.
      DESC

      sdk_example 'carts/rotate-token'

      parameter name: 'x-spree-api-key', in: :header, type: :string, required: true
      parameter name: 'x-spree-token', in: :header, type: :string, required: true, description: 'Current cart token'
      parameter name: 'Idempotency-Key', in: :header, type: :string, required: false,
                description: 'Unique key for request idempotency. A retry with the same key gets the same new token.'
      parameter name: :cart_id, in: :path, type: :string, required: true, description: 'Cart prefixed ID'

      response '200', 'token replaced' do
        let(:guest_cart) { create(:cart_with_line_items, store: store, customer: nil) }
        let(:'x-spree-api-key') { api_key.token }
        let(:'x-spree-token') { guest_cart.token }
        let(:cart_id) { guest_cart.prefixed_id }

        schema '$ref' => '#/components/schemas/Cart'

        run_test! do |response|
          token = JSON.parse(response.body)['token']
          expect(token).to be_present
          expect(token).not_to eq(guest_cart.token)
          expect(guest_cart.reload.token).to eq(token)
        end
      end
    end
  end

  path '/api/v3/store/carts/{id}/complete' do
    post 'Complete cart' do
      tags 'Carts'
      produces 'application/json'
      security [{ api_key: [], bearer_auth: [] }, { api_key: [], order_token: [] }]
      description 'Completes the cart and finalizes the purchase. Returns an Order (not Cart). ' \
                  'Authorize via x-spree-token header (guest) or JWT Bearer token (authenticated user).'

      sdk_example 'carts/complete'

      parameter name: 'x-spree-api-key', in: :header, type: :string, required: true
      parameter name: 'Authorization', in: :header, type: :string, required: false
      parameter name: 'x-spree-token', in: :header, type: :string, required: false
      parameter name: :id, in: :path, type: :string, required: true, description: 'Cart prefixed ID'

      response '200', 'cart completed (guest via cart token)' do
        let!(:guest_cart) do
          create(:delivery_method)
          cart = create(:cart_with_line_items, store: store, customer: nil)
          cart.update!(email: 'guest@example.com', ship_address: create(:address), bill_address: create(:address))
          cart.rebuild_fulfillments!
          cart.set_fulfillments_cost
          create(:payment, cart: cart.reload, amount: cart.total, payment_method: create(:check_payment_method))
          cart.reload
        end
        let(:'x-spree-api-key') { api_key.token }
        let(:'x-spree-token') { guest_cart.token }
        let(:id) { guest_cart.prefixed_id }

        schema '$ref' => '#/components/schemas/Order'

        run_test! do |response|
          expect(JSON.parse(response.body)['completed_at']).to be_present
        end
      end

      response '200', 'cart completed' do
        let(:completable_order) do
          create(:delivery_method)
          order = create(:cart_with_line_items, store: store, customer: user)
          order.update!(email: user.email, ship_address: create(:address), bill_address: create(:address))
          order.rebuild_fulfillments!
          order.set_fulfillments_cost
          payment_method = create(:check_payment_method)
          create(:payment, cart: order.reload, amount: order.total, payment_method: payment_method)
          order.reload
        end
        let!(:_ensure_order) { completable_order }
        let(:'x-spree-api-key') { api_key.token }
        let(:'Authorization') { "Bearer #{jwt_token}" }
        let(:id) { completable_order.prefixed_id }

        schema '$ref' => '#/components/schemas/Order'

        run_test! do |response|
          data = JSON.parse(response.body)
          expect(data['id']).to start_with('or_')
          expect(data['completed_at']).to be_present
        end
      end

      response '422', 'cannot complete' do
        let!(:order) { create(:cart_with_line_items, store: store, customer: user) }
        let(:'x-spree-api-key') { api_key.token }
        let(:'Authorization') { "Bearer #{jwt_token}" }
        let(:id) { order.prefixed_id }

        schema '$ref' => '#/components/schemas/ErrorResponse'

        run_test!
      end
    end
  end
end
