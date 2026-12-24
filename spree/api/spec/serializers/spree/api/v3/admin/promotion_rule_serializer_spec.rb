# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Spree::Api::V3::Admin::PromotionRuleSerializer do
  let(:store) { @default_store }
  let(:promotion) { Spree::Promotion.create!(name: 'Promo', code: 'CODE-1', starts_at: 1.hour.ago) }
  let(:base_params) { { store: store, currency: 'USD' } }

  describe 'preferences masking' do
    # Currency is the simplest concrete subclass of PromotionRule. As
    # with the action serializer spec, we splice a `:password` preference
    # into its schema for the duration of the example so the masking
    # path can be asserted without a full new STI subclass.
    let(:rule) do
      rule = Spree::Promotion::Rules::Currency.create!(promotion: promotion, preferred_currency: 'USD')
      rule.preferences[:api_secret] = 'sk_rule_super_secret_value'

      stubbed_schema = [
        { key: :currency, type: :string, default: nil },
        { key: :api_secret, type: :password, default: nil }
      ]
      allow(rule.class).to receive(:preference_schema).and_return(stubbed_schema)
      allow(rule.class).to receive(:preference_definitions).and_return(rule.class.preference_definitions.merge(api_secret: { type: :password }))
      rule
    end

    subject(:payload) { described_class.new(rule, params: base_params).to_h }

    it 'masks `:password` preferences in the serialized payload' do
      expect(payload['preferences']['api_secret']).to eq(Spree::Preferences::Masking.mask('sk_live_extremely_secret_value'))
    end

    it 'never includes the plaintext secret anywhere in the payload' do
      expect(payload.to_json).not_to include('sk_rule_super_secret_value')
    end

    it 'returns non-password preferences in plaintext' do
      expect(payload['preferences']['currency']).to eq('USD')
    end
  end

  describe 'channel rule embeds' do
    let(:channel) { Spree::Channel.create!(name: 'Channel 1', code: 'channel-1', store: store) }
    let(:rule) do
      Spree::Promotion::Rules::Channel.create!(promotion: promotion, preferred_channel_ids: [channel.id])
    end

    subject(:payload) { described_class.new(rule, params: base_params).to_h }

    it 'embeds the selected channels with prefixed IDs' do
      expect(payload['channels'].map { |c| c['id'] }).to contain_exactly(channel.prefixed_id)
    end
  end

  describe 'market rule embeds' do
    let(:market) do
      Spree::Market.create!(
        countries: [Spree::Country.by_iso('FR')],
        name: 'Market 1',
        currency: 'USD',
        default_locale: 'en',
        store: store
      )
    end
    let(:rule) do
      Spree::Promotion::Rules::Market.create!(promotion: promotion, preferred_market_ids: [market.id])
    end

    subject(:payload) { described_class.new(rule, params: base_params).to_h }

    it 'embeds the selected markets with prefixed IDs' do
      expect(payload['markets'].map { |m| m['id'] }).to contain_exactly(market.prefixed_id)
    end
  end
end
