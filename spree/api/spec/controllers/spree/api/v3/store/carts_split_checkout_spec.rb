require 'spec_helper'

# What a customer gets back when their basket held several sellers' goods: one
# purchase, with the per-seller orders inside it.
RSpec.describe Spree::Api::V3::Store::CartsController, 'split checkout', type: :controller do
  use_record_fixtures

  render_views

  include_context 'API v3 Store'

  let(:seller) { spree_sellers(:northwind) }

  before do
    request.headers['X-Spree-Api-Key'] = api_key.token
    request.headers['Authorization'] = "Bearer #{jwt_token}"
    if Spree::DeliveryMethod.none?
      Spree::DeliveryMethod.create!(
        name: 'UPS Ground 1',
        calculator: Spree::Calculator::Shipping::FlatRate.new(preferred_amount: 10)
      )
    end
  end

  # A basket of the operator's own goods plus one seller's — the mixed case.
  let(:cart) do
    cart = spree_carts(:other_filled)
    Spree::LineItem.create!(cart: cart, variant: spree_variants(:shirt), quantity: 1, price: 10)
    cart.update!(customer: user)
    cart.update!(email: user.email, ship_address: spree_addresses(:home), bill_address: spree_addresses(:office))

    seller_line = cart.line_items.reload.last
    seller_line.variant.update!(seller: seller)
    seller_line.update_columns(seller_id: seller.id)

    cart.rebuild_fulfillments!
    cart.set_fulfillments_cost
    cart.reload.recalculate_totals!
    Spree::Payment.create!(
      payment_method: spree_payment_methods(:credit_card),
      source: spree_credit_cards(:ready_to_ship).tap { |card| card.number = '4111111111111111' },
      response_code: 'BGS-1',
      cart: cart,
      amount: cart.reload.total
    ).tap(&:create_payment_profile)
    cart
  end

  it 'answers with the group rather than one of the orders' do
    post :complete, params: { id: cart.prefixed_id }

    expect(response).to have_http_status(:ok)
    expect(json_response['id']).to start_with('ogrp_')
    expect(json_response['orders'].size).to eq(2)
  end

  it 'shows the customer one total for the purchase' do
    post :complete, params: { id: cart.prefixed_id }

    expect(BigDecimal(json_response['total'])).to eq(cart.reload.total)
  end

  it 'nests each seller’s order with its own items and total' do
    post :complete, params: { id: cart.prefixed_id }

    orders = json_response['orders']
    expect(orders.map { |order| order['items'].size }).to all(eq(1))
    expect(orders.sum { |order| BigDecimal(order['total']) }).to eq(cart.reload.total)
  end

  it 'lets the client retry with the group id it was given' do
    post :complete, params: { id: cart.prefixed_id }
    group_id = json_response['id']

    post :complete, params: { id: group_id }

    expect(response).to have_http_status(:ok)
    expect(json_response['id']).to eq(group_id)
  end

  it 'leaves an unsplit checkout answering with a bare order' do
    plain = spree_carts(:filled).tap { |cart| cart.update!(customer: user) }
    plain.update!(email: user.email, ship_address: spree_addresses(:cabin), bill_address: spree_addresses(:office))
    plain.rebuild_fulfillments!
    plain.set_fulfillments_cost
    Spree::Payment.create!(
      payment_method: spree_payment_methods(:credit_card),
      source: spree_credit_cards(:ready_to_ship).tap { |card| card.number = '4111111111111111' },
      response_code: 'BGS-2',
      cart: plain,
      amount: plain.reload.total
    ).tap(&:create_payment_profile)

    post :complete, params: { id: plain.prefixed_id }

    expect(response).to have_http_status(:ok)
    expect(json_response['id']).to start_with('or_')
  end
end
