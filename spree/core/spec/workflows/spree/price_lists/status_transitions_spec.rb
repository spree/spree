require 'spec_helper'

RSpec.describe 'Spree::PriceLists status workflows' do
  use_record_fixtures :catalog

  describe Spree::PriceLists::Activate do
    # A list needs something to apply to before it goes live; a rule is the
    # cheapest way to give one that.
    def priced_list(**attrs)
      Spree::PriceList.create!(name: 'Price List', **attrs).tap do |list|
        Spree::PriceRules::VolumeRule.create!(price_list: list, preferred_min_quantity: 2)
      end
    end

    it 'activates a list that is already due' do
      price_list = priced_list

      expect { described_class.call(price_list: price_list) }.to change { price_list.reload.status }.from('draft').to('active')
    end

    it 'schedules a list whose start date has not arrived' do
      price_list = priced_list(starts_at: 1.week.from_now)

      described_class.call(price_list: price_list)

      expect(price_list.reload.status).to eq('scheduled')
    end

    # No rules, no catalog, no products: it would apply to everyone and price
    # nothing. Fine as a draft being built up; refused as a live list.
    it 'refuses a list with nothing to apply to' do
      price_list = Spree::PriceList.create!(name: 'Price List 1')

      result = described_class.call(price_list: price_list)

      expect(result).not_to be_success
      expect(price_list.reload.status).to eq('draft')
      expect(price_list.errors[:base]).to be_present
    end

    it 'accepts a list that has products even without rules' do
      price_list = Spree::PriceList.create!(name: 'Price List 2')
      Spree::Price.create!(variant: spree_variants(:large_mug), currency: 'USD', amount: 9, price_list: price_list)

      expect(described_class.call(price_list: price_list)).to be_success
    end

    it 'accepts a catalog-owned list with nothing else' do
      catalog = Spree::Catalog.create!(name: 'Wholesale Catalog 1', active: true, store: @default_store)
      price_list = Spree::PriceList.create!(name: 'Price List 3', store: @default_store, catalog: catalog)

      expect(described_class.call(price_list: price_list)).to be_success
    end
  end

  describe Spree::PriceLists::Deactivate do
    it 'takes the list out of effect' do
      price_list = Spree::PriceList.create!(name: 'Price List 4', status: 'active')

      expect { described_class.call(price_list: price_list) }.to change { price_list.reload.status }.from('active').to('inactive')
    end
  end
end
