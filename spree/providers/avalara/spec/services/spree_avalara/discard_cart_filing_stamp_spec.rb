require 'spec_helper'

RSpec.describe SpreeAvalara::DiscardCartFilingStamp do
  use_record_fixtures

  let(:store) { spree_stores(:other) }
  let(:cart) { Spree::Cart.create!(currency: 'USD', store: store) }
  let(:order) { Spree::Order.create!(email: 'buyer@example.com', store: store) }

  it 'runs wherever a cart is copied onto an order' do
    expect(Spree.cart_copiers).to include(described_class)
  end

  # The storefront writes a cart's metadata, and the order starts with it.
  it 'takes the keys a filed sale is stamped with off the new order' do
    order.update_column(:metadata, { 'avalara_company_code' => 'SOMEONE-ELSE', 'avalara_transaction_id' => '5', 'gift' => 'yes' })

    described_class.call(cart: cart, order: order, line_item_map: {})

    expect(order.metadata).to eq('gift' => 'yes')
    expect(order.reload.metadata).to eq('gift' => 'yes')
  end

  it 'leaves an order without them alone' do
    order.update_column(:metadata, { 'gift' => 'yes' })
    expect(order).not_to receive(:update_column)

    described_class.call(cart: cart, order: order, line_item_map: {})

    expect(order.reload.metadata).to eq('gift' => 'yes')
  end

  it 'covers checkout' do
    ready_cart = spree_carts(:ready_to_complete)
    ready_cart.update_column(:metadata, { 'avalara_company_code' => 'SOMEONE-ELSE', 'avalara_transaction_id' => '5', 'gift' => 'yes' })

    result = Spree::Carts::Complete.call(cart: ready_cart.reload)

    expect(result).to be_success, -> { result.error.inspect }
    expect(result.value).to be_a(Spree::Order)
    expect(result.value.reload.metadata).to eq('gift' => 'yes')
  end

  # The draft order a quote or a buyer's request is built from is a copy of a
  # shopper's cart too.
  it 'covers the draft order built from a cart' do
    Spree::LineItem.create!(variant: spree_variants(:shirt), quantity: 1, price: 10, cart: cart, order: nil)
    cart.update_column(:metadata, { 'avalara_company_code' => 'SOMEONE-ELSE', 'gift' => 'yes' })

    draft = Spree::Orders::CreateFromCart.call(cart: cart.reload).value

    expect(draft.reload.metadata).to eq('gift' => 'yes')
  end
end
