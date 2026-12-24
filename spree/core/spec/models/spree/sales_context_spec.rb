require 'spec_helper'

RSpec.describe Spree::SalesContext do
  use_record_fixtures

  let(:store) { @default_store }
  let(:market) do
    Spree::Market.create!(
      countries: [Spree::Country.by_iso('FR')],
      name: 'Europe',
      currency: 'EUR',
      default_locale: 'de',
      tax_inclusive: true,
      store: store
    )
  end

  # Market availability narrows what a buyer may order, before catalogs do
  # (docs/plans/6.1-product-market-availability.md).
  describe '#orderable_variants' do
    let(:product) { spree_products(:shirt) }

    it "leaves out a product the sale's market excludes" do
      product.update!(market_availability: 'all_except', market_ids: [market.prefixed_id])

      expect(described_class.new(store: store, market: market).orderable_variants).not_to include(product.default_variant)
      expect(described_class.new(store: store, market: store.default_market).orderable_variants).to include(product.default_variant)
    end
  end

  describe 'validation' do
    it "takes the market's currency and default language when none is given" do
      context = described_class.new(store: store, market: market)

      expect(context).to be_valid
      expect(context.currency).to eq('EUR')
      expect(context.locale).to eq('de')
    end

    it "refuses a currency other than the market's" do
      context = described_class.new(store: store, market: market, currency: 'usd')

      expect(context).not_to be_valid
      expect(context.errors[:currency]).to be_present
    end

    it 'picks a market selling the requested currency when none is chosen' do
      market
      context = described_class.new(store: store, currency: 'eur')

      expect(context.market).to eq(market)
      expect(context).to be_valid
    end

    it 'refuses a currency no market sells' do
      market
      context = described_class.new(store: store, currency: 'JPY')

      expect(context).not_to be_valid
      expect(context.errors[:currency]).to be_present
    end

    it 'refuses a language the market does not offer' do
      context = described_class.new(store: store, market: market, locale: 'ja')

      expect(context).not_to be_valid
      expect(context.errors[:locale]).to be_present
    end
  end

  describe '#company' do
    let(:customer) { spree_customers(:jane) }

    it "keeps a placed sale's company, even none" do
      expect(Spree::Company).not_to receive(:sole_standing_for)

      expect(described_class.new(store: store, customer: customer, resolve_company: false).company).to be_nil
    end

    it 'looks up the company the customer stands in for a new sale' do
      company = Spree::Company.new(name: 'Acme Corp 1', store: store)
      allow(Spree::Company).to receive(:sole_standing_for).with(store: store, customer: customer).and_return(company)

      expect(described_class.new(store: store, customer: customer).company).to eq(company)
    end
  end

  describe '#sellable_variants' do
    let(:product) { spree_products(:lamp) }
    let(:context) { described_class.new(store: store, market: market) }

    before do
      next if product.publication_for(store.default_channel)

      Spree::ProductPublication.create!(product: product, channel: store.default_channel)
    end

    it 'skips variants without a price in the currency' do
      expect(context.sellable_variants).not_to include(product.default_variant)
    end

    context 'when only a price list prices it in the currency' do
      let(:price_list) { Spree::PriceList.create!(name: 'Price List 1', status: 'active', store: store) }

      before { Spree::Price.create!(variant: product.default_variant, currency: 'EUR', amount: 10, price_list: price_list) }

      it 'offers it when the list applies to the buyer' do
        expect(context.sellable_variants).to include(product.default_variant)
      end

      it 'skips it when the list is not active' do
        price_list.update!(status: 'draft')

        expect(context.sellable_variants).not_to include(product.default_variant)
      end

      it 'skips it when the list belongs to another buyer' do
        Spree::PriceRules::UserRule.create!(price_list: price_list, preferred_user_ids: [spree_customers(:jane).id])

        expect(context.sellable_variants).not_to include(product.default_variant)
      end
    end
  end
end
