require 'spec_helper'

describe Spree::PriceAdjustmentTier, type: :model do
  let(:catalog) { Spree::Catalog.create!(name: 'Wholesale Catalog 1', active: true, store: @default_store) }
  let(:price_list) do
    Spree::PriceList.create!(name: 'Price List 1', store: @default_store, catalog: catalog, price_adjustment_percentage: -5)
  end

  describe 'validations' do
    # At -100 every derived price is zero.
    it 'refuses a discount of 100% or more' do
      band = ->(pct) { Spree::PriceAdjustmentTier.new(price_list: price_list, min_quantity: 10, percentage: pct) }

      expect(band.call(-100)).not_to be_valid
      expect(band.call(-99.999)).to be_valid
    end

    # A factor of exactly 1 makes the list decline to price the line, so a
    # band reading "no further discount here" would fall through to the next
    # list instead. Removing the band is how a ladder stops.
    it 'refuses a band of zero rather than accepting one that does nothing' do
      expect(Spree::PriceAdjustmentTier.new(price_list: price_list, min_quantity: 10, percentage: 0)).not_to be_valid
    end

    # Replacing a full ladder marks the old bands for destruction and builds
    # the new ones, so a cap counting the database would see both halves.
    it 'lets a full ladder be replaced with one the same size' do
      (2..(described_class::MAXIMUM_TIERS_PER_LIST + 1)).each do |quantity|
        Spree::PriceAdjustmentTier.create!(percentage: -10, price_list: price_list, min_quantity: quantity)
      end

      replacement = (100..(99 + described_class::MAXIMUM_TIERS_PER_LIST)).map do |quantity|
        { min_quantity: quantity, percentage: '-7' }
      end

      expect(price_list.update(price_adjustment_tiers: replacement)).to be(true)
      expect(price_list.reload.price_adjustment_tiers.count).to eq(described_class::MAXIMUM_TIERS_PER_LIST)
    end

    it 'still refuses a replacement one past the cap' do
      replacement = (100..(100 + described_class::MAXIMUM_TIERS_PER_LIST)).map do |quantity|
        { min_quantity: quantity, percentage: '-7' }
      end

      expect(price_list.update(price_adjustment_tiers: replacement)).to be(false)
    end

    it 'refuses a ladder past the cap' do
      (2..(described_class::MAXIMUM_TIERS_PER_LIST + 1)).each do |quantity|
        Spree::PriceAdjustmentTier.create!(percentage: -10, price_list: price_list, min_quantity: quantity)
      end

      extra = Spree::PriceAdjustmentTier.new(percentage: -10, price_list: price_list, min_quantity: 500)

      expect(extra).not_to be_valid
      expect(extra.errors.messages[:base].first).to include('at most 10')
    end
  end
end
