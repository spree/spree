# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Spree::Api::V3::Admin::PriceRuleSerializer do
  use_record_fixtures

  let(:store) { @default_store }
  let(:price_list) { Spree::PriceList.create!(name: 'Price List 1', store: store) }
  let(:base_params) { { store: store, currency: 'USD' } }

  subject(:payload) { described_class.new(rule, params: base_params).to_h }

  describe 'market rule' do
    let(:market) do
      Spree::Market.create!(
        countries: [Spree::Country.by_iso('FR')],
        name: 'Market 1',
        currency: 'USD',
        default_locale: 'en',
        store: store
      )
    end
    let(:other_market) do
      Spree::Market.create!(
        countries: [Spree::Country.by_iso('DE')],
        name: 'Market 2',
        currency: 'USD',
        default_locale: 'en',
        store: store
      )
    end
    let(:rule) do
      r = Spree::PriceRules::MarketRule.create!(price_list: price_list)
      r.preferred_market_ids = [market.id, other_market.id]
      r.save!
      r
    end

    it 'embeds the related markets' do
      ids = payload['markets'].map { |m| m['id'] }
      expect(ids).to contain_exactly(market.prefixed_id, other_market.prefixed_id)
    end

    it 'does not embed unrelated associations' do
      expect(payload).not_to have_key('customer_groups')
      expect(payload).not_to have_key('customers')
    end
  end

  describe 'customer group rule' do
    let(:customer_group) { Spree::CustomerGroup.create!(name: 'Customer Group 1', store: store) }
    let(:rule) do
      r = Spree::PriceRules::CustomerGroupRule.create!(price_list: price_list)
      r.preferred_customer_group_ids = [customer_group.id]
      r.save!
      r
    end

    it 'embeds the related customer groups' do
      ids = payload['customer_groups'].map { |g| g['id'] }
      expect(ids).to contain_exactly(customer_group.prefixed_id)
    end

    it 'does not embed unrelated associations' do
      expect(payload).not_to have_key('markets')
      expect(payload).not_to have_key('customers')
    end
  end

  describe 'user (customer) rule' do
    let(:user) { spree_customers(:jane) }
    let(:rule) do
      r = Spree::PriceRules::UserRule.create!(price_list: price_list)
      r.preferred_user_ids = [user.id]
      r.save!
      r
    end

    # The records ride along only for a caller who may read customers; the
    # controller sets the param from that permission.
    it 'embeds the related customers under the `customers` key for a caller who may read them' do
      payload = described_class.new(rule, params: base_params.merge(customer_records: true)).to_h

      expect(payload['customers'].map { |c| c['id'] }).to contain_exactly(user.prefixed_id)
    end

    it 'leaves the customer records out for everyone else' do
      expect(payload).not_to have_key('customers')
    end

    it 'does not embed unrelated associations' do
      expect(payload).not_to have_key('markets')
      expect(payload).not_to have_key('customer_groups')
    end
  end

  describe 'channel rule' do
    let(:channel) { Spree::Channel.create!(name: 'Channel 1', code: 'channel-1', store: store) }
    let(:rule) do
      r = Spree::PriceRules::ChannelRule.create!(price_list: price_list)
      r.preferred_channel_ids = [channel.id]
      r.save!
      r
    end

    it 'embeds the related channels' do
      ids = payload['channels'].map { |c| c['id'] }
      expect(ids).to contain_exactly(channel.prefixed_id)
    end

    it 'does not embed unrelated associations' do
      expect(payload).not_to have_key('markets')
      expect(payload).not_to have_key('customer_groups')
      expect(payload).not_to have_key('customers')
    end
  end

  describe 'rule without embedded associations' do
    let(:rule) do
      Spree::PriceRules::VolumeRule.create!(price_list: price_list, preferred_min_quantity: 5)
    end

    it 'omits all embed keys' do
      expect(payload).not_to have_key('markets')
      expect(payload).not_to have_key('customer_groups')
      expect(payload).not_to have_key('customers')
      expect(payload).not_to have_key('channels')
    end
  end

  describe 'prefixed-ID decoding via the API surface' do
    let(:market) do
      Spree::Market.create!(
        countries: [Spree::Country.by_iso('IT')],
        name: 'Market 3',
        currency: 'USD',
        default_locale: 'en',
        store: store
      )
    end
    let(:rule) { Spree::PriceRules::MarketRule.create!(price_list: price_list) }

    it 'stores raw IDs when the wire sends prefixed IDs' do
      rule.preferred_market_ids = [market.prefixed_id]
      expect(rule.preferred_market_ids).to eq([market.id.to_s])
    end
  end
end
