require 'spec_helper'

RSpec.describe Spree::OrderRouting::Strategy::Reducer, type: :model do
  use_record_fixtures

  let(:order) { Spree::Order.new(customer: spree_customers(:jane), store: @default_store) }

  let(:loc_a) { create_stock_location(name: 'A', default: true) }
  let(:loc_b) { create_stock_location(name: 'B') }
  let(:loc_c) { create_stock_location(name: 'C') }
  let(:locations) { [loc_a, loc_b, loc_c] }

  # Test rule that returns canned rankings instead of running real logic.
  def fake_rule(rankings)
    instance_double(Spree::OrderRoutingRule).tap do |dbl|
      allow(dbl).to receive(:rank) { |_o, _locs| rankings }
    end
  end

  def ranking(loc, rank)
    Spree::OrderRoutingRule::LocationRanking.new(location: loc, rank: rank)
  end

  it 'returns nil when no locations are eligible' do
    expect(described_class.new([], order: order).pick([])).to be_nil
  end

  it 'returns the unique winner of the first rule that has one' do
    rules = [
      fake_rule([ranking(loc_a, nil), ranking(loc_b, nil), ranking(loc_c, nil)]), # all abstain
      fake_rule([ranking(loc_a, 5),   ranking(loc_b, 1),   ranking(loc_c, 5)])    # B wins
    ]

    expect(described_class.new(rules, order: order).pick(locations)).to eq(loc_b)
  end

  it 'carries ties forward to the next rule' do
    rules = [
      fake_rule([ranking(loc_a, 0),   ranking(loc_b, 0),   ranking(loc_c, 1)]),   # A & B tie
      fake_rule([ranking(loc_a, 5),   ranking(loc_b, 1),   ranking(loc_c, 0)])    # B beats A in tied set
    ]

    expect(described_class.new(rules, order: order).pick(locations)).to eq(loc_b)
  end

  it 'falls back to the default location when rules tie all the way through' do
    rules = [
      fake_rule([ranking(loc_a, 0),   ranking(loc_b, 0),   ranking(loc_c, 0)])    # all tie
    ]

    expect(described_class.new(rules, order: order).pick(locations)).to eq(loc_a)  # loc_a is default
  end

  it 'falls back to default when there are no rules at all' do
    expect(described_class.new([], order: order).pick(locations)).to eq(loc_a)
  end

  it 'ignores abstaining (nil) rankings' do
    rules = [
      fake_rule([ranking(loc_a, nil), ranking(loc_b, nil), ranking(loc_c, 0)])    # only C ranked
    ]

    expect(described_class.new(rules, order: order).pick(locations)).to eq(loc_c)
  end

  describe '#rank_all' do
    let(:variant) { spree_variants(:large_mug) }
    let(:minimize_splits) { Spree::OrderRouting::Rules::MinimizeSplits.new }

    before do
      order.line_items.build(variant: variant, quantity: 2)
      stock(loc_a, 0)
      stock(loc_b, 5)
      stock(loc_c, 5)
    end

    def stock(location, count_on_hand)
      location.stock_level_or_create(variant).update!(count_on_hand: count_on_hand)
    end

    it 'ranks every location by the rules in turn, loading the stock once', :aggregate_failures do
      order.preferred_stock_location = loc_c
      reducer = described_class.new([Spree::OrderRouting::Rules::PreferredLocation.new, minimize_splits], order: order)
      stock_queries = 0
      count = ->(event) { stock_queries += 1 if event.payload[:sql].include?(Spree::StockLevel.table_name) }

      ranked = ActiveSupport::Notifications.subscribed(count, 'sql.active_record') { reducer.rank_all(locations) }

      expect(ranked).to eq([loc_c, loc_b, loc_a])
      expect(stock_queries).to eq(1)
    end

    it 'reads the stock again for the next ranking' do
      reducer = described_class.new([minimize_splits], order: order)
      expect(reducer.rank_all(locations)).to eq([loc_b, loc_c, loc_a])

      stock(loc_a, 5)
      stock(loc_b, 0)

      expect(reducer.rank_all(locations)).to eq([loc_a, loc_c, loc_b])
    end

    it 'asks a custom rule again about the locations still to be ranked' do
      asked = []
      rule = Class.new(Spree::OrderRoutingRule) do
        define_method(:rank) do |_order, remaining|
          asked << remaining
          remaining.map { |location| Spree::OrderRoutingRule::LocationRanking.new(location: location, rank: -location.id) }
        end
      end

      described_class.new([rule.new], order: order).rank_all(locations)

      expect(asked).to eq([[loc_a, loc_b, loc_c], [loc_a, loc_b], [loc_a]])
    end
  end
end
