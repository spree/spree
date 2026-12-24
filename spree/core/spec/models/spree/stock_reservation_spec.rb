require 'spec_helper'

describe Spree::StockReservation, type: :model do
  use_record_fixtures

  def build_reservation(order: spree_orders(:draft), **attributes)
    line_item = order.line_items.first

    described_class.new(
      order: order,
      line_item: line_item,
      stock_level: line_item.variant.stock_levels.first,
      quantity: 1,
      expires_at: 5.minutes.from_now,
      **attributes
    )
  end

  describe 'validations' do
    let(:reservation) { build_reservation }

    it 'requires positive integer quantity' do
      reservation.quantity = 0
      expect(reservation).to be_invalid
      expect(reservation.errors[:quantity]).to be_present

      reservation.quantity = -1
      expect(reservation).to be_invalid

      reservation.quantity = 1
      expect(reservation).to be_valid
    end

    it 'enforces uniqueness of line_item per stock_level' do
      reservation.save!
      duplicate = reservation.dup
      expect(duplicate).to be_invalid
      expect(duplicate.errors[:line_item_id]).to be_present
    end

    # Only a quantity change moves units between counters, so a hold that
    # changed levels would leave its units on the old one.
    it 'refuses to move a saved hold to another stock level' do
      reservation.save!
      reservation.stock_level = spree_stock_levels(:shirt)

      expect(reservation).to be_invalid
      expect(reservation.errors[:stock_level_id]).to be_present
    end
  end

  describe 'scopes' do
    let!(:active) { build_reservation.tap(&:save!) }
    let!(:expired) { build_reservation(order: spree_orders(:other_draft), expires_at: 1.minute.ago).tap(&:save!) }

    describe '.active' do
      it 'returns only reservations with future expires_at' do
        expect(Spree::StockReservation.active).to include(active)
        expect(Spree::StockReservation.active).not_to include(expired)
      end
    end

    describe '.expired' do
      it 'returns only reservations with past expires_at' do
        expect(Spree::StockReservation.expired).to include(expired)
        expect(Spree::StockReservation.expired).not_to include(active)
      end
    end

    describe '.for_order' do
      it 'returns reservations for the given order' do
        expect(Spree::StockReservation.for_order(active.order)).to include(active)
        expect(Spree::StockReservation.for_order(active.order)).not_to include(expired)
      end
    end
  end

  describe 'lifecycle helpers' do
    let(:reservation) { build_reservation.tap(&:save!) }

    describe '#active?' do
      it { expect(reservation).to be_active }

      it 'is false once expires_at passes' do
        reservation.update!(expires_at: 1.minute.ago)
        expect(reservation).not_to be_active
      end
    end
  end

  describe '.ttl_for' do
    it 'reads the order store preference when set' do
      order = spree_orders(:empty)
      order.store.update!(preferred_stock_reservation_ttl_minutes: 15)
      expect(described_class.ttl_for(order)).to eq(15.minutes)
    end

    it 'falls back to ten minutes without a store to ask' do
      expect(described_class.ttl_for(nil)).to eq(10.minutes)
    end
  end

  # The level's reserved figure is kept by the rows themselves, so every path
  # that creates, resizes or removes a reservation — a checkout, a cart being
  # emptied, a line item removed mid-checkout — moves it without knowing.
  describe 'the reserved counter' do
    let(:reservation) { build_reservation(quantity: 3).tap(&:save!) }
    let(:level) { reservation.stock_level }

    it 'follows the row through its life' do
      expect(level.reload.reserved_count).to eq(3)

      reservation.update!(quantity: 5)
      expect(level.reload.reserved_count).to eq(5)

      reservation.destroy
      expect(level.reload.reserved_count).to eq(0)
    end

    it 'is given back when the line item is removed underneath it' do
      reservation

      reservation.line_item.destroy

      expect(level.reload.reserved_count).to eq(0)
    end
  end
end
