require 'spec_helper'

# Integration scenarios for the default routing strategy. Per-rule semantics
# live in spec/models/spree/order_routing/rules/*. Reducer mechanics live in
# spec/models/spree/order_routing/strategy/reducer_spec.rb. This file just
# verifies the strategy plumbs them together end-to-end.
RSpec.describe Spree::OrderRouting::Strategy::Rules, type: :model do
  use_record_fixtures :catalog

  let(:store) { @default_store }
  let(:variant) { spree_variants(:large_mug) }

  let!(:default_loc) do
    Spree::StockLocation.create!(
      country_code: 'US',
      state_code: 'NY',
      active: true,
      backorderable_default: true,
      propagate_all_variants: false,
      name: 'Default',
      default: true
    )
  end
  let!(:preferred_loc) do
    Spree::StockLocation.create!(
      country_code: 'US',
      state_code: 'NY',
      active: true,
      backorderable_default: true,
      propagate_all_variants: false,
      name: 'Preferred',
      default: false
    )
  end

  let(:order) do
    Spree::Order.create!(
      customer: spree_customers(:jane),
      ship_address: spree_addresses(:home),
      store: store,
      line_items_attributes: [{ variant: variant, quantity: 1 }]
    )
  end

  before do
    [default_loc, preferred_loc].each do |loc|
      loc.stock_level_or_create(variant).update!(count_on_hand: 10)
    end
  end

  subject { described_class.new(order: order) }

  describe '#for_allocation (rules engaged)' do
    it 'routes to the default location when no preference is set' do
      packages = subject.for_allocation
      expect(packages.map(&:stock_location)).to all(eq(default_loc))
    end

    it 'routes to the preferred location when set on the order' do
      order.update!(preferred_stock_location: preferred_loc)

      packages = subject.for_allocation
      expect(packages.map(&:stock_location)).to all(eq(preferred_loc))
    end

    it "never allocates from a location the item's delivery profile does not cover" do
      variant.product.delivery_profile.default_origin_group.stock_locations = [default_loc]
      default_loc.stock_level_or_create(variant).update!(count_on_hand: 0, backorderable: false)

      packages = subject.for_allocation
      expect(packages.map(&:stock_location)).not_to include(preferred_loc)
    end

    it 'resolves the reducer from the strategy namespace' do
      stub_const(
        "#{described_class}::Reducer",
        Class.new do
          def initialize(*); end

          def rank_all(*)
            raise 'nested reducer should not be used'
          end
        end
      )

      packages = subject.for_allocation
      expect(packages.map(&:stock_location)).to all(eq(default_loc))
    end
  end
end
