require 'spec_helper'

describe Spree::StockReservations::ExpireJob do
  use_record_fixtures

  def reserve(order, expires_at:, quantity: 1)
    line_item = order.line_items.first
    Spree::StockReservation.create!(
      order: order,
      line_item: line_item,
      stock_level: line_item.variant.stock_levels.first,
      quantity: quantity,
      expires_at: expires_at
    )
  end

  it 'removes expired reservations and leaves active ones in place' do
    expired_a = reserve(spree_orders(:draft), expires_at: 1.minute.ago)
    expired_b = reserve(spree_orders(:other_draft), expires_at: 1.minute.ago)
    active = reserve(spree_orders(:placed), expires_at: 5.minutes.from_now)

    expect { described_class.perform_now }.to change(Spree::StockReservation, :count).by(-2)
    expect(Spree::StockReservation.where(id: [expired_a.id, expired_b.id])).to be_empty
    expect(Spree::StockReservation.find(active.id)).to be_present
  end

  it 'gives an expired reservation\'s units back to its level and leaves an active hold counted' do
    expired = reserve(spree_orders(:draft), quantity: 2, expires_at: 1.minute.ago)
    active = reserve(spree_orders(:other_draft), quantity: 3, expires_at: 5.minutes.from_now)

    described_class.perform_now

    expect(expired.stock_level.reload.reserved_count).to eq(0)
    expect(active.stock_level.reload.reserved_count).to eq(3)
  end
end
