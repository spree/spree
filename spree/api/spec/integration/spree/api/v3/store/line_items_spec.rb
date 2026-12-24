# frozen_string_literal: true

require 'swagger_helper'

RSpec.describe 'Cart Items API', type: :request, swagger_doc: 'api-reference/store.yaml' do
  use_record_fixtures

  include_context 'API v3 Store'

  let!(:order) { spree_carts(:empty).tap { |cart| cart.update!(customer: user) } }
  let!(:product) { spree_products(:shirt) }
  let!(:variant) { product.default_variant }
  let!(:line_item) { Spree::LineItem.create!(price: 10, order: order, variant: variant, quantity: 1) }
  let(:cart_id) { order.prefixed_id }

  path '/api/v3/store/carts/{cart_id}/items' do
    post 'Add item to cart' do
      tags 'Carts'
      consumes 'application/json'
      produces 'application/json'
      security [{ api_key: [], bearer_auth: [] }, { api_key: [], order_token: [] }]
      description 'Adds a variant to the cart. Creates a new line item or increases quantity if variant already in cart.'

      sdk_example 'carts/items-create'

      parameter name: 'x-spree-api-key', in: :header, type: :string, required: true
      parameter name: 'Authorization', in: :header, type: :string, required: false,
                description: 'Bearer token for authenticated customers'
      parameter name: 'x-spree-token', in: :header, type: :string, required: false,
                description: 'Order token for guest access'
      parameter name: :cart_id, in: :path, type: :string, required: true, description: 'Cart prefixed ID (e.g., cart_abc123)'
      parameter name: 'Idempotency-Key', in: :header, type: :string, required: false,
                description: 'Unique key for request idempotency.'
      request_body_for

      response '201', 'item added (guest via cart token)' do
        let!(:order) { Spree::Cart.create!(currency: 'USD', store: store, customer: nil) }
        let(:new_variant) do
          Spree::Product.create!(
            name: 'Linen Shirt',
            sku: 'LINEN-SHIRT',
            status: 'active',
            prices: [{ currency: 'USD', amount: 19.99 }],
            channels: [store.default_channel]
          ).default_variant
        end
        let(:'x-spree-api-key') { api_key.token }
        let(:'x-spree-token') { order.token }
        let(:body) { { variant_id: new_variant.prefixed_id, quantity: 2 } }

        schema '$ref' => '#/components/schemas/Cart'

        run_test! do |response|
          expect(JSON.parse(response.body)['number']).to eq(order.number)
        end
      end

      response '201', 'item added, returns updated cart' do
        let(:new_product) do
          Spree::Product.create!(
            name: 'Canvas Tote',
            sku: 'CANVAS-TOTE',
            status: 'active',
            prices: [{ currency: 'USD', amount: 19.99 }],
            channels: [store.default_channel]
          )
        end
        let(:new_variant) { new_product.default_variant }
        let(:'x-spree-api-key') { api_key.token }
        let(:'Authorization') { "Bearer #{jwt_token}" }
        let(:body) { { variant_id: new_variant.prefixed_id, quantity: 2 } }

        schema '$ref' => '#/components/schemas/Cart'

        run_test! do |response|
          data = JSON.parse(response.body)
          expect(data['id']).to start_with('cart_')
          expect(data['number']).to eq(order.number)
          expect(data['items'].first).to have_key('currency')
        end
      end

      response '201', 'gift card added for a recipient' do
        let(:gift_card_variant) do
          product = spree_products(:cap)
          product.update!(name: 'Gift Card', slug: 'gift-card', gift_card: true, prices: [{ currency: 'USD', amount: 50 }])
          product.default_variant
        end

        before { line_item.destroy! }

        let(:'x-spree-api-key') { api_key.token }
        let(:Authorization) { "Bearer #{jwt_token}" }
        let(:body) do
          { variant_id: gift_card_variant.prefixed_id, quantity: 1,
            recipient: { email: 'friend@example.com', name: 'Alex', message: 'Happy birthday!' } }
        end

        schema '$ref' => '#/components/schemas/Cart'

        run_test! do |response|
          item = JSON.parse(response.body)['items'].find { |line| line['variant_id'] == gift_card_variant.prefixed_id }
          expect(item['recipient']).to include('email' => 'friend@example.com', 'name' => 'Alex')
        end
      end

      response '201', 'item added with metadata' do
        let(:new_product) do
          Spree::Product.create!(
            name: 'Wool Scarf',
            sku: 'WOOL-SCARF',
            status: 'active',
            prices: [{ currency: 'USD', amount: 19.99 }],
            channels: [store.default_channel]
          )
        end
        let(:new_variant) { new_product.default_variant }
        let(:'x-spree-api-key') { api_key.token }
        let(:'Authorization') { "Bearer #{jwt_token}" }
        let(:body) { { variant_id: new_variant.prefixed_id, quantity: 1, metadata: { gift_message: 'Happy Birthday!' } } }

        run_test! do |_response|
          new_line_item = order.reload.line_items.find_by(variant: new_variant)
          expect(new_line_item.metadata).to include('gift_message' => 'Happy Birthday!')
        end
      end

      response '404', 'variant not found' do
        let(:'x-spree-api-key') { api_key.token }
        let(:'Authorization') { "Bearer #{jwt_token}" }
        let(:body) { { variant_id: 'invalid', quantity: 1 } }

        schema '$ref' => '#/components/schemas/ErrorResponse'

        run_test!
      end

      # A store rule registered on 'carts.add_item.validate' — a purchase
      # limit, a B2B eligibility check — rejects the add. The field name and
      # symbolic code come from the handler, so clients read it exactly like a
      # model validation failure.
      response '422', 'rejected by a store rule' do
        let(:new_product) do
          Spree::Product.create!(
            name: 'Leather Belt',
            sku: 'LEATHER-BELT',
            status: 'active',
            prices: [{ currency: 'USD', amount: 19.99 }],
            channels: [store.default_channel]
          )
        end
        let(:new_variant) { new_product.default_variant }
        let(:'x-spree-api-key') { api_key.token }
        let(:'Authorization') { "Bearer #{jwt_token}" }
        let(:body) { { variant_id: new_variant.prefixed_id, quantity: 99 } }

        before do
          Spree.hooks.register('carts.add_item.validate') do |workflow|
            next if workflow.quantity <= 10

            workflow.errors.add(:quantity, :purchase_limit_exceeded,
                                message: 'You can order at most 10 of this item.')
            workflow.reject!
          end
        end

        after { Spree.hooks.clear! }

        schema '$ref' => '#/components/schemas/ErrorResponse'

        run_test! do |response|
          data = JSON.parse(response.body)
          expect(data['error']['details']['quantity']).to eq(['You can order at most 10 of this item.'])
          expect(order.reload.line_items.count).to eq(1)
        end
      end
    end
  end

  path '/api/v3/store/carts/{cart_id}/items/{id}' do
    patch 'Update line item quantity' do
      tags 'Carts'
      consumes 'application/json'
      produces 'application/json'
      security [{ api_key: [], bearer_auth: [] }, { api_key: [], order_token: [] }]
      description 'Updates the quantity of a line item in the cart'

      sdk_example 'carts/items-update'

      parameter name: 'x-spree-api-key', in: :header, type: :string, required: true
      parameter name: 'Authorization', in: :header, type: :string, required: false
      parameter name: :cart_id, in: :path, type: :string, required: true, description: 'Cart prefixed ID'
      parameter name: :id, in: :path, type: :string, required: true, description: 'Line item ID'
      parameter name: 'x-spree-token', in: :header, type: :string, required: false
      request_body_for

      response '200', 'quantity updated (guest via cart token)' do
        let!(:order) { Spree::Cart.create!(currency: 'USD', store: store, customer: nil) }
        let(:'x-spree-api-key') { api_key.token }
        let(:'x-spree-token') { order.token }
        let(:id) { line_item.to_param }
        let(:body) { { quantity: 5 } }

        schema '$ref' => '#/components/schemas/Cart'

        run_test! do |_response|
          expect(line_item.reload.quantity).to eq(5)
        end
      end

      response '200', 'quantity updated, returns updated cart' do
        let(:'x-spree-api-key') { api_key.token }
        let(:'Authorization') { "Bearer #{jwt_token}" }
        let(:id) { line_item.to_param }
        let(:body) { { quantity: 5 } }

        schema '$ref' => '#/components/schemas/Cart'

        run_test! do |response|
          data = JSON.parse(response.body)
          expect(data['id']).to start_with('cart_')
          expect(data['number']).to eq(order.number)
          expect(line_item.reload.quantity).to eq(5)
        end
      end

      response '200', 'metadata updated on line item' do
        let(:'x-spree-api-key') { api_key.token }
        let(:'Authorization') { "Bearer #{jwt_token}" }
        let(:id) { line_item.to_param }
        let(:body) { { metadata: { engraving: 'J.D.' } } }

        run_test! do |_response|
          expect(line_item.reload.metadata).to include('engraving' => 'J.D.')
        end
      end

      # Quantity changes run the same rules as adding, but a rejection here is
      # NOT an error: the item keeps its previous quantity and the reason comes
      # back in the cart's warnings, so a client updating several lines still
      # gets the ones that were allowed.
      response '200', 'quantity change rejected, reported in warnings' do
        let(:'x-spree-api-key') { api_key.token }
        let(:'Authorization') { "Bearer #{jwt_token}" }
        let(:id) { line_item.to_param }
        let(:body) { { quantity: 99 } }

        before do
          Spree.hooks.register('carts.upsert_items.validate') do |workflow|
            next if workflow.quantity <= 10

            workflow.errors.add(:quantity, :purchase_limit_exceeded,
                                message: 'You can order at most 10 of this item.')
            workflow.reject!
          end
        end

        after { Spree.hooks.clear! }

        schema '$ref' => '#/components/schemas/Cart'

        run_test! do |response|
          data = JSON.parse(response.body)
          expect(data['warnings'].first['code']).to eq('purchase_limit_exceeded')
          expect(line_item.reload.quantity).to eq(1)
        end
      end
    end

    delete 'Remove line item from cart' do
      tags 'Carts'
      produces 'application/json'
      security [{ api_key: [], bearer_auth: [] }, { api_key: [], order_token: [] }]
      description 'Removes a line item from the cart'

      sdk_example 'carts/items-delete'

      parameter name: 'x-spree-api-key', in: :header, type: :string, required: true
      parameter name: 'Authorization', in: :header, type: :string, required: false
      parameter name: :cart_id, in: :path, type: :string, required: true, description: 'Cart prefixed ID'
      parameter name: :id, in: :path, type: :string, required: true
      parameter name: 'x-spree-token', in: :header, type: :string, required: false

      response '200', 'line item removed (guest via cart token)' do
        let!(:order) { Spree::Cart.create!(currency: 'USD', store: store, customer: nil) }
        let(:'x-spree-api-key') { api_key.token }
        let(:'x-spree-token') { order.token }
        let(:id) { line_item.to_param }

        schema '$ref' => '#/components/schemas/Cart'

        run_test! do |_response|
          expect(order.reload.line_items).to be_empty
        end
      end

      response '200', 'line item removed, returns updated cart' do
        let(:'x-spree-api-key') { api_key.token }
        let(:'Authorization') { "Bearer #{jwt_token}" }
        let(:id) { line_item.to_param }

        schema '$ref' => '#/components/schemas/Cart'

        run_test! do |response|
          expect(order.reload.line_items).to be_empty
          data = JSON.parse(response.body)
          expect(data['id']).to start_with('cart_')
          expect(data['number']).to eq(order.number)
        end
      end

      response '404', 'line item not found' do
        let(:'x-spree-api-key') { api_key.token }
        let(:'Authorization') { "Bearer #{jwt_token}" }
        let(:id) { 'non-existent' }

        schema '$ref' => '#/components/schemas/ErrorResponse'

        run_test!
      end
    end
  end
end
