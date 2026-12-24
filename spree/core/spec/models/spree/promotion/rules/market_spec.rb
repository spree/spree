require 'spec_helper'

describe Spree::Promotion::Rules::Market, type: :model do
  use_record_fixtures

  let(:store) { @default_store }
  let(:promotion) { Spree::Promotion.create!(name: 'Promo', code: 'CODE-1', starts_at: 1.hour.ago, store: store) }
  let(:rule) { described_class.new(promotion: promotion) }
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

  describe '#applicable?' do
    it 'returns true for orders' do
      expect(rule.applicable?(Spree::Order.new(customer: spree_customers(:jane)))).to be true
    end

    it 'returns false for non-orders' do
      expect(rule.applicable?('not an order')).to be false
    end
  end

  describe '#eligible?' do
    context 'when no markets are configured' do
      before { rule.preferred_market_ids = [] }

      it 'is not eligible' do
        expect(rule).not_to be_eligible(Spree::Order.new(customer: spree_customers(:jane), store: store))
      end
    end

    context "when the order's market is in the configured list" do
      before { rule.preferred_market_ids = [market.id] }

      it 'is eligible' do
        expect(rule).to be_eligible(Spree::Order.new(customer: spree_customers(:jane), store: store, market: market))
      end
    end

    context "when the order's market is not in the configured list" do
      before { rule.preferred_market_ids = [market.id] }

      it 'is not eligible' do
        expect(rule).not_to be_eligible(Spree::Order.new(customer: spree_customers(:jane), store: store, market: other_market))
      end
    end

    context 'when the order matches one of multiple configured markets' do
      before { rule.preferred_market_ids = [market.id, other_market.id] }

      it 'is eligible' do
        expect(rule).to be_eligible(Spree::Order.new(customer: spree_customers(:jane), store: store, market: other_market))
      end
    end

    context 'when configured with prefixed IDs' do
      before { rule.preferred_market_ids = [market.prefixed_id] }

      it 'decodes them and matches' do
        expect(rule).to be_eligible(Spree::Order.new(customer: spree_customers(:jane), store: store, market: market))
      end
    end
  end

  describe '#markets' do
    it 'returns the configured markets scoped to the store' do
      rule.preferred_market_ids = [market.id]
      expect(rule.markets).to contain_exactly(market)
    end

    it 'returns none when unconfigured' do
      expect(rule.markets).to be_empty
    end
  end

  context 'when configured with a market from another store' do
    let(:other_store) { spree_stores(:other) }
    let(:foreign_market) do
      Spree::Market.create!(
        countries: [Spree::Country.by_iso('IT')],
        name: 'Market 3',
        currency: 'USD',
        default_locale: 'en',
        store: other_store
      )
    end

    it 'rejects the foreign ID' do
      expect { rule.preferred_market_ids = [foreign_market.id] }.to raise_error(ActiveRecord::RecordNotFound)
    end
  end
end
