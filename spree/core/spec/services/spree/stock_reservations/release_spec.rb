require 'spec_helper'

describe Spree::StockReservations::Release do
  use_record_fixtures

  let(:order) { spree_orders(:draft_pair) }

  def reserve(line_item, quantity: 1)
    Spree::StockReservation.create!(
      order: line_item.order,
      line_item: line_item,
      stock_level: line_item.variant.stock_levels.first,
      quantity: quantity,
      expires_at: 10.minutes.from_now
    )
  end

  it 'deletes every reservation belonging to the order' do
    reservation_a = reserve(spree_line_items(:draft_pair_first))
    reservation_b = reserve(spree_line_items(:draft_pair_second))
    untouched = reserve(spree_line_items(:draft))

    expect { described_class.call(order: order) }.to change(Spree::StockReservation, :count).by(-2)
    expect(Spree::StockReservation.where(id: [reservation_a.id, reservation_b.id])).to be_empty
    expect(Spree::StockReservation.find(untouched.id)).to be_present
  end

  it 'gives the held units back to the level' do
    reservation = reserve(spree_line_items(:draft_pair_first), quantity: 4)
    level = reservation.stock_level
    expect(level.reload.reserved_count).to eq(4)

    described_class.call(order: order)

    expect(level.reload.reserved_count).to eq(0)
  end

  it 'returns success even when no reservations exist' do
    result = described_class.call(order: order)
    expect(result).to be_success
  end
end
