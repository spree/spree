require 'spec_helper'

RSpec.describe Spree::CollectionRules::Sale, type: :model do
  use_record_fixtures

  let(:store) { @default_store }
  let(:collection) do
    Spree::Collection.create!(
      name: 'Automatic Collection 1',
      automatic: true,
      rules_match_policy: 'all',
      store: store
    )
  end

  describe '#apply' do
    let!(:on_sale) { spree_products(:belt).tap { |product| product.update!(prices: [{ currency: 'USD', amount: 10, compare_at_amount: 12 }]) } }
    let!(:regular) { spree_products(:shirt).tap { |product| product.update!(prices: [{ currency: 'USD', amount: 10 }]) } }
    let(:scope) { store.products.where(id: [on_sale.id, regular.id]) }

    it 'matches the products on sale, or the ones that are not' do
      expect(Spree::CollectionRules::Sale.new(
        value: 'true',
        match_policy: 'is_equal_to',
        collection: collection
      ).apply(scope)).to contain_exactly(on_sale)
      expect(Spree::CollectionRules::Sale.new(
        value: 'true',
        match_policy: 'is_not_equal_to',
        collection: collection
      ).apply(scope)).to contain_exactly(regular)
    end

    it 'reads the rule currency rather than the store default' do
      eur_sale = spree_products(:cap).tap { |product| product.update!(prices: [{ currency: 'USD', amount: 10 }]) }
      Spree::Price.create!(variant: eur_sale.default_variant, currency: 'EUR', amount: 8, compare_at_amount: 9)
      rule = Spree::CollectionRules::Sale.new(
        value: 'true',
        match_policy: 'is_equal_to',
        collection: collection,
        preferred_currency: 'EUR'
      )

      expect(rule.apply(store.products)).to contain_exactly(eur_sale)
    end
  end

  it 'needs no value' do
    expect(Spree::CollectionRules::Sale.new(match_policy: 'is_equal_to', collection: collection, value: nil)).to be_valid
  end

  it 'keeps the relations 6.0 also accepted working, under their names now' do
    rule = Spree::CollectionRules::Sale.new(value: 'true', collection: collection, match_policy: 'does_not_contain')

    expect(rule).to be_valid
    expect(rule.match_policy).to eq('is_not_equal_to')
    expect(Spree::CollectionRules::Sale.new(value: 'true', collection: collection, match_policy: 'starts_with')).not_to be_valid
  end
end
