require 'spec_helper'

RSpec.describe SpreeAvalara::DiscardCartFilingStamp do
  let(:store) { create(:store) }
  let(:cart) { create(:cart, store: store) }
  let(:order) { create(:order, store: store) }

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
    ready_cart = create(:cart_ready_to_complete, store: @default_store)
    ready_cart.update_column(:metadata, { 'avalara_company_code' => 'SOMEONE-ELSE', 'avalara_transaction_id' => '5', 'gift' => 'yes' })

    result = Spree::Carts::Complete.call(cart: ready_cart.reload)

    expect(result).to be_success, -> { result.error.inspect }
    expect(result.value).to be_a(Spree::Order)
    expect(result.value.reload.metadata).to eq('gift' => 'yes')
  end

  # The draft order a quote or a buyer's request is built from is a copy of a
  # shopper's cart too.
  it 'covers the draft order built from a cart' do
    create(:line_item, cart: cart, order: nil)
    cart.update_column(:metadata, { 'avalara_company_code' => 'SOMEONE-ELSE', 'gift' => 'yes' })

    draft = Spree::Orders::CreateFromCart.call(cart: cart.reload).value

    expect(draft.reload.metadata).to eq('gift' => 'yes')
  end
end
