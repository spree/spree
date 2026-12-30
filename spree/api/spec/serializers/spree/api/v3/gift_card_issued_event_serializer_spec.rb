require 'spec_helper'

RSpec.describe Spree::Api::V3::GiftCardIssuedEventSerializer do
  use_record_fixtures

  let(:store) { @default_store }
  let(:order) { spree_orders(:placed) }
  let(:line_item) do
    product = spree_products(:cap).tap { |cap| cap.update!(gift_card: true) }
    Spree::LineItem.create!(order: order, variant: product.default_variant, quantity: 1, price: 10)
  end
  let(:gift_card) { Spree::GiftCard.create!(line_item: line_item, store: store, amount: 50) }

  subject(:payload) { JSON.parse(described_class.new(gift_card, params: { store: store, currency: order.currency }).serialize) }

  it 'names the order and line and masks the code' do
    expect(payload['order_id']).to eq(order.prefixed_id)
    expect(payload['line_item_id']).to eq(line_item.prefixed_id)
    expect(payload['code']).to eq(gift_card.masked_code)
  end

  it 'carries the recipient the buyer named' do
    line_item.assign_gift_card_recipient(email: 'friend@example.com', name: 'Alex')

    expect(payload['recipient']).to include('email' => 'friend@example.com', 'name' => 'Alex')
  end

  it 'carries no recipient when the card goes to the buyer' do
    expect(payload['recipient']).to be_nil
  end
end
