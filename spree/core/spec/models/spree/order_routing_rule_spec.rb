require 'spec_helper'

RSpec.describe Spree::OrderRoutingRule, type: :model do
  use_record_fixtures


  it_behaves_like 'type labels'

  let(:store) { @default_store }
  let(:channel) { store.default_channel }

  describe 'validations' do
    it 'rejects rules whose channel belongs to a different store' do
      foreign_channel = spree_stores(:other).default_channel
      rule = Spree::OrderRouting::Rules::PreferredLocation.new(
        store: store, channel: foreign_channel, position: 1
      )

      expect(rule).not_to be_valid
      expect(rule.errors[:channel]).to include(I18n.t('spree.errors.messages.channel_store_mismatch'))
    end

    it 'rejects a present-but-unregistered STI type' do
      rule = Spree::OrderRouting::Rules::PreferredLocation.new(store: store, channel: channel, position: 1)
      rule.type = 'Spree::OrderRoutingRule'
      expect(rule).not_to be_valid
      expect(rule.errors[:type]).to be_present
    end

    it 'defaults position to the end of the channel list when omitted' do
      # Destroying the seeded rule compacts the list to positions 1-2
      # (acts_as_list), so the re-created rule lands at 3.
      channel.order_routing_rules.find_by(type: 'Spree::OrderRouting::Rules::PreferredLocation').destroy!

      rule = Spree::OrderRouting::Rules::PreferredLocation.create!(store: store, channel: channel)
      expect(rule.position).to eq(3)
    end
  end

  describe '.subclasses_with_preference_schema' do
    it 'enumerates registered kinds with localized labels and descriptions' do
      entry = described_class.subclasses_with_preference_schema.find { |e| e[:type] == 'default_location' }

      expect(entry[:label]).to eq('Default location')
      expect(entry[:description]).to be_present
      expect(entry[:schema]).to include('type' => 'object', 'properties' => {})
    end
  end

  describe '#rank' do
    let(:order) { Spree::Order.new(customer: spree_customers(:jane), store: store) }
    let(:locations) do
      [create_stock_location(name: 'Location 1')]
    end

    it 'is implemented by subclasses' do
      rule = channel.order_routing_rules.find_by(type: 'Spree::OrderRouting::Rules::DefaultLocation')
      rankings = rule.rank(order, locations)
      expect(rankings).to all(be_a(Spree::OrderRoutingRule::LocationRanking))
    end

    it 'raises NotImplementedError on the base class' do
      rule = described_class.new(store: store, channel: channel, position: 99)
      expect { rule.rank(order, locations) }.to raise_error(NotImplementedError)
    end
  end
end
