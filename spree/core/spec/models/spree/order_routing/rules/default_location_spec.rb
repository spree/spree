require 'spec_helper'

RSpec.describe Spree::OrderRouting::Rules::DefaultLocation, type: :model do
  use_record_fixtures

  let(:store) { @default_store }
  let(:order) { Spree::Order.new(customer: spree_customers(:jane), store: store) }

  subject(:rule) { described_class.new(store: store, position: 1) }

  it 'ranks the default location 0 and others 1' do
    default_loc = Spree::StockLocation.create!(
      name: 'Location 1',
      country_code: 'US',
      state_code: 'NY',
      active: true,
      backorderable_default: true,
      propagate_all_variants: false,
      default: true
    )
    secondary = Spree::StockLocation.create!(
      name: 'Location 2',
      country_code: 'US',
      state_code: 'NY',
      active: true,
      backorderable_default: true,
      propagate_all_variants: false,
      default: false
    )

    rankings = rule.rank(order, [default_loc, secondary])

    expect(rankings.find { |r| r.location == default_loc }.rank).to eq(0)
    expect(rankings.find { |r| r.location == secondary }.rank).to eq(1)
  end
end
