# frozen_string_literal: true

require 'spec_helper'

# A declined card is kept as a failed payment. The shopper's order pages need
# it to tell them the order still has to be paid, so the Store API lists every
# payment with its status.
RSpec.describe Spree::Api::V3::PurchaseSummary do
  let(:store) { @default_store }

  def serialize(serializer, record)
    JSON.parse(serializer.new(record, params: { store: store, currency: record.currency }).to_json)
  end

  it 'lists a failed payment on an order with its status' do
    order = create(:completed_order_with_totals, store: store)
    failed = create(:payment, order: order, amount: order.total, status: 'failed')
    completed = create(:payment, order: order, amount: order.total, status: 'completed')

    payments = serialize(Spree::Api::V3::OrderSerializer, order.reload)['payments']

    expect(payments.map { |payment| payment.values_at('id', 'status') }).to contain_exactly(
      [failed.prefixed_id, 'failed'], [completed.prefixed_id, 'completed']
    )
  end

  it 'lists a declined attempt on a cart' do
    cart = create(:cart_ready_for_delivery, store: store)
    failed = create(:payment, cart: cart, order: nil, amount: cart.total, status: 'failed')

    payments = serialize(Spree::Api::V3::CartSerializer, cart.reload)['payments']

    expect(payments.pluck('id')).to eq([failed.prefixed_id])
  end
end
