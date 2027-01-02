require 'spec_helper'

describe Spree::StockReservations::Extend do
  use_record_fixtures

  let(:store) { @default_store }
  let(:order) { spree_orders(:draft) }
  let!(:reservation) { reserve(spree_line_items(:draft)) }

  before { stub_store_preferences(store, stock_reservation_ttl_minutes: 12) }

  def reserve(line_item)
    Spree::StockReservation.create!(
      order: line_item.order,
      line_item: line_item,
      stock_level: line_item.variant.stock_levels.first,
      quantity: 1,
      expires_at: 1.minute.from_now
    )
  end

  context 'when stock_reservations_enabled is true' do
    before { stub_store_preferences(store, stock_reservations_enabled: true) }

    it 'pushes expires_at out by the store TTL' do
      freeze_time do
        described_class.call(cart: order)
        expect(reservation.reload.expires_at).to be_within(1.second).of(12.minutes.from_now)
      end
    end

    it 'updates only this order\'s reservations' do
      other_reservation = reserve(spree_line_items(:other_draft))
      original_other_expires_at = other_reservation.expires_at

      described_class.call(cart: order)

      expect(other_reservation.reload.expires_at).to be_within(1.second).of(original_other_expires_at)
    end
  end

  context 'when stock_reservations_enabled is false' do
    before { stub_store_preferences(store, stock_reservations_enabled: false) }

    it 'leaves expires_at untouched' do
      original = reservation.expires_at
      described_class.call(cart: order)
      expect(reservation.reload.expires_at).to be_within(1.second).of(original)
    end
  end
end
