require 'spec_helper'

describe Spree::PriceRules::MarketRule, type: :model do
  use_record_fixtures

  let(:price_list) { Spree::PriceList.create!(name: 'Price List 1') }
  let(:rule) { Spree::PriceRules::MarketRule.create!(price_list: price_list) }
  # Markets are store-scoped via `parse_on_set: normalize_id_preference(scope: …)`,
  # so all markets referenced here live in the same store as the rule.
  let(:market) do
    Spree::Market.create!(
      countries: [Spree::Country.by_iso('FR')],
      name: 'Market 1',
      currency: 'USD',
      default_locale: 'en',
      store: price_list.store
    )
  end
  let(:variant) { spree_variants(:large_mug) }

  describe '#applicable?' do
    context 'when market_ids preference is empty' do
      before { rule.preferred_market_ids = [] }

      it 'returns true for any market' do
        context = Spree::Pricing::Context.new(variant: variant, currency: 'USD', market: market)
        expect(rule.applicable?(context)).to be true
      end
    end

    context 'when market_ids preference is set' do
      before { rule.preferred_market_ids = [market.id] }

      it 'returns true when context market matches' do
        context = Spree::Pricing::Context.new(variant: variant, currency: 'USD', market: market)
        expect(rule.applicable?(context)).to be true
      end

      it 'returns false when context market does not match' do
        other_market = Spree::Market.create!(
          countries: [Spree::Country.by_iso('DE')],
          name: 'Market 2',
          currency: 'USD',
          default_locale: 'en',
          store: price_list.store
        )
        context = Spree::Pricing::Context.new(variant: variant, currency: 'USD', market: other_market)
        expect(rule.applicable?(context)).to be false
      end

      it 'returns false when context has no market' do
        # `Spree::Pricing::Context` falls back to `Spree::Current.market`
        # when none is passed, so stub the fallback to truly mimic the
        # no-market case (e.g. pricing a guest cart with no inferred market).
        allow(Spree::Current).to receive(:market).and_return(nil)
        context = Spree::Pricing::Context.new(variant: variant, currency: 'USD', market: nil)
        expect(rule.applicable?(context)).to be false
      end
    end
  end

  describe '#preferred_market_ids=' do
    it 'rejects a market that belongs to another store' do
      other_store = spree_stores(:other)
      cross_store_market = Spree::Market.create!(
        countries: [Spree::Country.by_iso('IT')],
        name: 'Market 3',
        currency: 'USD',
        default_locale: 'en',
        store: other_store
      )
      expect {
        rule.preferred_market_ids = [cross_store_market.prefixed_id]
      }.to raise_error(ActiveRecord::RecordNotFound)
    end
  end

  describe '#markets' do
    let(:other_market) do
      Spree::Market.create!(
        countries: [Spree::Country.by_iso('ES')],
        name: 'Market 4',
        currency: 'USD',
        default_locale: 'en',
        store: price_list.store
      )
    end

    it 'returns the markets matching the preferred IDs' do
      rule.preferred_market_ids = [market.id, other_market.id]
      expect(rule.markets).to contain_exactly(market, other_market)
    end

    it 'returns empty when no markets are set' do
      rule.preferred_market_ids = []
      expect(rule.markets).to be_empty
    end
  end
end
