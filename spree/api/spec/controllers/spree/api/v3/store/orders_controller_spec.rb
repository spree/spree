require 'spec_helper'

RSpec.describe Spree::Api::V3::Store::OrdersController, type: :controller do
  use_record_fixtures

  render_views

  include_context 'API v3 Store'

  before do
    request.headers['X-Spree-Api-Key'] = api_key.token
  end

  # A guest checkout that split: each order holds one seller's item, in a
  # parcel from their own warehouse by their own delivery method.
  def create_split_checkout(cart, orders)
    group = Spree::OrderGroup.create!(store: store, cart: cart, token: cart.token, currency: 'USD', email: 'guest@example.com')
    orders.each do |order|
      seller = Spree::Seller.create!(store: store, name: "Seller of #{order.number}", status: 'approved', terms_accepted_at: Time.current)
      order.update!(order_group: group, seller: seller, customer: nil, status: 'placed', completed_at: Time.current)
      order.line_items.each { |line_item| line_item.update_columns(seller_id: seller.id) }
      fulfillment = order.fulfillments.first
      fulfillment.update!(stock_location: Spree::StockLocation.create!(store: store, name: "#{seller.name} warehouse", country_code: 'US'))
      fulfillment.delivery_rates.destroy_all
      fulfillment.add_delivery_method(
        Spree::DeliveryMethod.create!(name: "#{seller.name} delivery", calculator: Spree::Calculator::Shipping::FlatRate.new(preferred_amount: 10)),
        true
      )
    end
    group.tap { group.orders.reload }
  end

  describe 'GET #show' do
    let(:order) { spree_orders(:placed).tap { |order| order.update!(customer: user) } }

    context 'authenticated user' do
      before do
        request.headers['Authorization'] = "Bearer #{jwt_token}"
      end

      it 'returns the order' do
        get :show, params: { id: order.to_param }

        expect(response).to have_http_status(:ok)
        expect(json_response['number']).to eq(order.number)
      end

      it 'returns order with expected attributes' do
        get :show, params: { id: order.to_param }

        expect(json_response['id']).to eq(order.prefixed_id)
        expect(json_response['number']).to eq(order.number)
      end
    end

    context 'with the cart handle after completion' do
      let(:cart) { spree_carts(:filled) }
      let!(:completed_order) do
        spree_orders(:other_placed).tap { |order| order.update!(customer: nil, cart: cart, token: cart.token) }
      end

      before { cart.update_columns(completed_at: Time.current) }

      # The storefront keeps the cart id through checkout; after completion
      # the same handle + cart token must resolve the resulting order.
      it 'resolves the order created from that cart' do
        request.headers['x-spree-token'] = cart.token

        get :show, params: { id: cart.prefixed_id }

        expect(response).to have_http_status(:ok)
        expect(json_response['id']).to eq(completed_order.prefixed_id)
        expect(json_response['number']).to eq(completed_order.number)
      end

      it 'returns not found without the matching token' do
        request.headers['x-spree-token'] = 'wrong-token'

        get :show, params: { id: cart.prefixed_id }

        expect(response).to have_http_status(:not_found)
      end
    end

    # A basket that reached several sellers divided into one order per seller
    # and the cart handle moved up to the group holding them, so no order
    # carries it any more. The confirmation page asks with the handle it has
    # and has to be given the whole purchase.
    context 'with the cart handle after a checkout that split across sellers' do
      let(:cart) { spree_carts(:filled) }
      let!(:group) do
        create_split_checkout(cart, spree_orders(:draft, :other_draft))
      end

      before do
        cart.update_columns(completed_at: Time.current)
        request.headers['x-spree-token'] = cart.token
      end

      it 'resolves the cart handle to the group' do
        get :show, params: { id: cart.prefixed_id }

        expect(response).to have_http_status(:ok)
        expect(json_response['id']).to eq(group.prefixed_id)
        expect(json_response['number']).to eq(group.number)
      end

      it 'answers with every seller’s items rather than one order’s' do
        get :show, params: { id: cart.prefixed_id }

        expect(json_response['orders'].size).to eq(2)
        expect(json_response['orders'].sum { |order| order['items'].size }).to eq(2)
      end

      it 'sums the delivery the children were quoted' do
        get :show, params: { id: cart.prefixed_id }

        expect(BigDecimal(json_response['delivery_total'])).
          to eq(group.orders.sum(&:delivery_total))
      end

      it 'carries the payment the group was charged, which no child holds' do
        payment = Spree::Payment.create!(
          payment_method: spree_payment_methods(:credit_card),
          source: spree_credit_cards(:ready_to_ship),
          response_code: 'BGS-1',
          order: nil,
          order_group: group,
          amount: group.total
        )

        get :show, params: { id: cart.prefixed_id }

        expect(json_response['payments'].map { |row| row['id'] }).to eq([payment.prefixed_id])
        expect(json_response['orders'].flat_map { |order| order['payments'] }).to be_empty
      end

      # Completion hands the client a group id; re-reading with it must work
      # the same way +carts#complete+ already accepts it on retry.
      it 'resolves the group’s own id too' do
        get :show, params: { id: group.prefixed_id }

        expect(response).to have_http_status(:ok)
        expect(json_response['id']).to eq(group.prefixed_id)
      end

      it 'returns not found without the matching token' do
        request.headers['x-spree-token'] = 'wrong-token'

        get :show, params: { id: cart.prefixed_id }

        expect(response).to have_http_status(:not_found)
      end

      it 'runs no more queries for a checkout that reached more sellers' do
        larger_cart = spree_carts(:other_filled)
        larger_cart.update_columns(completed_at: Time.current)
        create_split_checkout(larger_cart, spree_orders(:placed, :other_placed, :third_placed))

        count_queries = lambda do |handle, token|
          request.headers['x-spree-token'] = token
          queries = 0
          counter = ->(*, payload) { queries += 1 unless payload[:name] == 'SCHEMA' || payload[:sql].match?(/\A(BEGIN|COMMIT|SAVEPOINT|RELEASE)/) }
          ActiveSupport::Notifications.subscribed(counter, 'sql.active_record') { get :show, params: { id: handle } }
          queries
        end

        # The store under test is one object: the first request looks up its markets for good.
        count_queries.call(cart.prefixed_id, cart.token)

        expect(count_queries.call(larger_cart.prefixed_id, larger_cart.token)).
          to eq(count_queries.call(cart.prefixed_id, cart.token))
      end
    end

    context 'with spree token' do
      let(:guest_order) { spree_orders(:other_placed).tap { |order| order.update!(customer: nil) } }

      it 'returns the order for guest with valid token' do
        request.headers['x-spree-token'] = guest_order.token
        get :show, params: { id: guest_order.to_param }

        expect(response).to have_http_status(:ok)
        expect(json_response['number']).to eq(guest_order.number)
      end

      it 'returns not found with invalid token' do
        request.headers['x-spree-token'] = 'invalid'
        get :show, params: { id: guest_order.to_param }

        expect(response).to have_http_status(:not_found)
      end

      it 'returns not found without token' do
        get :show, params: { id: guest_order.to_param }

        expect(response).to have_http_status(:not_found)
      end
    end

    context 'error handling' do
      before do
        request.headers['Authorization'] = "Bearer #{jwt_token}"
      end

      it 'returns not found for invalid order id' do
        get :show, params: { id: 'or_invalid' }

        expect(response).to have_http_status(:not_found)
      end

      it 'returns not found for other users order' do
        other_order = spree_orders(:other_placed)
        get :show, params: { id: other_order.to_param }

        expect(response).to have_http_status(:not_found)
      end

      it 'returns not found for incomplete orders' do
        incomplete_order = spree_orders(:draft).tap { |order| order.update!(customer: user) }
        get :show, params: { id: incomplete_order.to_param }

        expect(response).to have_http_status(:not_found)
      end
    end
  end
end
