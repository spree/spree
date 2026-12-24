require 'spec_helper'

RSpec.describe Spree::StockLevels::BulkUpsert do
  use_record_fixtures :catalog

  let(:store) { @default_store }
  let(:variant) { spree_variants(:large_mug) }
  let(:location) do
    store.stock_locations.first || Spree::StockLocation.create!(
      name: 'Location 1',
      country_code: 'US',
      state_code: 'NY',
      active: true,
      backorderable_default: true,
      propagate_all_variants: false,
      store: store
    )
  end

  def level_for(variant, location, count)
    Spree::StockLevel.find_or_create_by!(variant: variant, stock_location: location) do |level|
      level.count_on_hand = count
    end
  end

  describe 'setting a figure' do
    it 'corrects the shelf to the count given' do
      level = level_for(variant, location, 5)

      result = described_class.call(store: store, rows: [
        { variant_id: variant.prefixed_id, stock_location_id: location.prefixed_id, count_on_hand: 40 }
      ])

      expect(result).to be_success
      expect(level.reload.count_on_hand).to eq(40)
    end

    it 'takes a raw id as well as a prefixed one' do
      level = level_for(variant, location, 5)

      described_class.call(store: store, rows: [
        { variant_id: variant.id, stock_location_id: location.id, count_on_hand: 12 }
      ])

      expect(level.reload.count_on_hand).to eq(12)
    end

    # Stock changes are recorded as movements so a merchant can see why a
    # figure changed; writing the column straight would leave a hole.
    it 'records the change as a movement' do
      level = level_for(variant, location, 5)

      expect {
        described_class.call(store: store, rows: [
          { variant_id: variant.prefixed_id, stock_location_id: location.prefixed_id, count_on_hand: 40 }
        ])
      }.to change { level.reload.stock_movements.count }.by(1)
    end

    it 'labels the movement as the feed when the row gives no reason' do
      level = level_for(variant, location, 5)

      described_class.call(store: store, rows: [
        { variant_id: variant.prefixed_id, stock_location_id: location.prefixed_id, count_on_hand: 40 }
      ])

      expect(level.reload.stock_movements.last.reason).to eq('Inventory feed')
    end

    it 'labels the movement with the reason the row gives' do
      level = level_for(variant, location, 5)

      described_class.call(store: store, rows: [
        { variant_id: variant.prefixed_id, stock_location_id: location.prefixed_id, adjustment: 3, reason: 'received' }
      ])

      expect(level.reload.stock_movements.last.reason).to eq('Received')
    end

    it 'fails naming the row a record refused, and writes no row' do
      first = level_for(spree_variants(:large_hoodie), location, 5)
      level = level_for(variant, location, 5)

      count_before = first.count_on_hand

      result = described_class.call(store: store, rows: [
        { variant_id: first.variant.prefixed_id, stock_location_id: location.prefixed_id, count_on_hand: 9 },
        { variant_id: variant.prefixed_id, stock_location_id: location.prefixed_id, count_on_hand: 9, reason: 'a' * 256 }
      ])

      expect(result).to be_failure
      expect(result.error.value[:rows]).to contain_exactly(a_hash_including(index: 1))
      expect(result.error.to_s).to start_with('Row 1:')
      expect(first.reload.count_on_hand).to eq(count_before)
      expect(first.stock_movements).to be_empty
      expect(level.reload.stock_movements).to be_empty
    end
  end

  # The scoping lives here rather than in the one controller that used to do
  # it: a row reaching `find_or_initialize_by` unscoped writes to whichever
  # shelf the id names, including another merchant's.
  describe 'a row naming another store' do
    let(:other_store) do
      Spree::Store.create!(
        name: 'Other Store 1',
        url: 'other1.example.com',
        mail_from_address: 'no-reply@example.com',
        default_currency: 'USD',
        supported_currencies: 'USD,EUR,GBP',
        code: "other-#{SecureRandom.hex(4)}"
      )
    end

    it 'leaves their shelf alone' do
      theirs = Spree::Product.create!(
        name: 'Product 1',
        sku: 'PRODUCT-1',
        status: 'active',
        prices: [{ currency: 'USD', amount: 19.99 }],
        store: other_store
      ).variants.first || Spree::Variant.create!(
        sku: 'SKU-2',
        prices: [{ currency: 'USD', amount: 19.99 }],
        product: Spree::Product.create!(name: 'Product 2', sku: 'PRODUCT-2', status: 'active', prices: [{ currency: 'USD', amount: 19.99 }],
                                        store: other_store)
      )
      their_location = Spree::StockLocation.create!(
        name: 'Location 2',
        country_code: 'US',
        state_code: 'NY',
        active: true,
        backorderable_default: true,
        propagate_all_variants: false,
        store: other_store
      )
      their_level = level_for(theirs, their_location, 7)

      result = described_class.call(store: store, rows: [
        { variant_id: theirs.prefixed_id, stock_location_id: their_location.prefixed_id, count_on_hand: 999 }
      ])

      expect(result).to be_success
      expect(result.value[:stock_level_count]).to eq(0)
      expect(their_level.reload.count_on_hand).to eq(7)
    end

    it 'applies the rows that are ours and skips the rest' do
      ours = level_for(variant, location, 1)
      theirs = Spree::Product.create!(
        name: 'Product 3',
        sku: 'PRODUCT-3',
        status: 'active',
        prices: [{ currency: 'USD', amount: 19.99 }],
        store: other_store
      ).variants.first || Spree::Variant.create!(
        sku: 'SKU-4',
        prices: [{ currency: 'USD', amount: 19.99 }],
        product: Spree::Product.create!(name: 'Product 4', sku: 'PRODUCT-4', status: 'active', prices: [{ currency: 'USD', amount: 19.99 }],
                                        store: other_store)
      )

      result = described_class.call(store: store, rows: [
        { variant_id: variant.prefixed_id, stock_location_id: location.prefixed_id, count_on_hand: 20 },
        { variant_id: theirs.prefixed_id, stock_location_id: location.prefixed_id, count_on_hand: 999 }
      ])

      expect(result.value[:stock_level_count]).to eq(1)
      expect(ours.reload.count_on_hand).to eq(20)
    end
  end

  describe 'nothing to do' do
    it 'succeeds with no rows' do
      expect(described_class.call(store: store, rows: [])).to be_success
    end

    it 'ignores a row naming no variant' do
      result = described_class.call(store: store, rows: [{ count_on_hand: 5 }])

      expect(result.value[:stock_level_count]).to eq(0)
    end
  end
end
