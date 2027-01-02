require 'spec_helper'

RSpec.describe Spree::CollectionRules::AvailableOn, type: :model do
  use_record_fixtures :catalog

  let(:store) { @default_store }
  let(:collection) do
    Spree::Collection.create!(
      name: 'Automatic Collection 1',
      automatic: true,
      rules_match_policy: 'all',
      store: store
    )
  end

  describe '#apply' do
    let!(:recent_product) { spree_products(:shirt).tap { |p| p.update_columns(available_on: 1.day.ago) } }
    let!(:old_product) do
      spree_products(:cap).tap { |p| p.update_columns(available_on: 90.days.ago, created_at: 90.days.ago) }
    end

    it 'matches products created or available within the window' do
      rule = described_class.new(match_policy: 'is_equal_to', collection: collection, value: 30)

      result = rule.apply(store.products.not_archived)

      expect(result).to include(recent_product)
      expect(result).not_to include(old_product)
    end

    # Saved while the host's time zone database still had the old name; a
    # Debian 13 image without tzdata-legacy does not know it.
    it 'reads the window in a store zone saved under an old name' do
      allow(collection.store).to receive(:preferred_timezone).and_return('Asia/Calcutta')
      rule = build(:available_on_collection_rule, :is_equal_to, collection: collection, value: 30)

      result = rule.apply(store.products.not_archived)

      expect(result).to include(recent_product)
      expect(result).not_to include(old_product)
    end

    it 'returns the scope unchanged for an unhandled match policy' do
      rule = described_class.new(collection: collection, value: 30, match_policy: 'is_not_equal_to')

      result = rule.apply(store.products.not_archived)

      expect(result).to include(recent_product, old_product)
    end
  end
end
