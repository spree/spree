require 'spec_helper'

RSpec.describe Spree::OrderRouting::Rules::MinimizeSplits, type: :model do
  use_record_fixtures

  let(:store) { @default_store }

  let(:variant_a) { spree_variants(:large_mug) }
  let(:variant_b) { spree_variants(:large_hoodie) }
  let(:order) do
    Spree::Order.new(customer: spree_customers(:jane), store: store).tap do |o|
      o.line_items << Spree::LineItem.new(price: 10, variant: variant_a, quantity: 1, order: o)
      o.line_items << Spree::LineItem.new(price: 10, variant: variant_b, quantity: 1, order: o)
    end
  end

  let(:full_coverage) do
    Spree::StockLocation.create!(
      name: 'Location 1',
      country_code: 'US',
      state_code: 'NY',
      active: true,
      backorderable_default: true,
      propagate_all_variants: false
    )
  end
  let(:half_coverage) do
    Spree::StockLocation.create!(
      name: 'Location 2',
      country_code: 'US',
      state_code: 'NY',
      active: true,
      backorderable_default: true,
      propagate_all_variants: false
    )
  end

  before do
    full_coverage.stock_level_or_create(variant_a).update!(count_on_hand: 10)
    full_coverage.stock_level_or_create(variant_b).update!(count_on_hand: 10)
    half_coverage.stock_level_or_create(variant_a).update!(count_on_hand: 10)
    # variant_b: no stock item / 0 count at half_coverage so coverage is 1.
  end

  subject(:rule) { described_class.new(store: store, position: 1) }

  it 'ranks higher-coverage locations lower (better)' do
    rankings = rule.rank(order, [full_coverage, half_coverage])

    full_rank = rankings.find { |r| r.location == full_coverage }.rank
    half_rank = rankings.find { |r| r.location == half_coverage }.rank

    expect(full_rank).to be < half_rank
    expect(full_rank).to eq(-2)  # negative coverage
    expect(half_rank).to eq(-1)
  end
end
