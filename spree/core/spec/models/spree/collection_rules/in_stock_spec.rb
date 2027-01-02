require 'spec_helper'

RSpec.describe Spree::CollectionRules::InStock, type: :model do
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
  let!(:stocked) { spree_products(:shirt).tap { |product| product.default_variant.stock_levels.update_all(count_on_hand: 5) } }
  let!(:sold_out) do
    spree_products(:cap).tap do |product|
      product.default_variant.stock_levels.update_all(count_on_hand: 0, backorderable: false)
    end
  end

  it 'takes no value' do
    expect(described_class.new(match_policy: 'is_equal_to', collection: collection, value: nil)).to be_valid
  end

  it 'matches products that can be sold now, or the others when negated' do
    rule = described_class.new(match_policy: 'is_equal_to', collection: collection)

    expect(rule.apply(store.products)).to include(stocked)
    expect(rule.apply(store.products)).not_to include(sold_out)
    rule.match_policy = 'is_not_equal_to'
    expect(rule.apply(store.products)).to include(sold_out)
    expect(rule.apply(store.products)).not_to include(stocked)
  end
end
