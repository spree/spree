require 'spec_helper'

RSpec.describe Spree::CollectionRules::Price, type: :model do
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
  let!(:cheap) { spree_products(:shirt).tap { |product| product.update!(prices: [{ currency: 'USD', amount: 20 }]) } }
  let!(:dear) { spree_products(:cap).tap { |product| product.update!(prices: [{ currency: 'USD', amount: 80 }]) } }
  let!(:exact) { spree_products(:belt).tap { |product| product.update!(prices: [{ currency: 'USD', amount: 50 }]) } }
  let(:scope) { store.products.where(id: [cheap.id, dear.id, exact.id]) }

  def rule(**attributes)
    described_class.new(match_policy: 'less_than', value: '50', collection: collection, **attributes)
  end

  it 'compares base prices in the store default currency, strictly' do
    expect(rule(match_policy: 'less_than').apply(scope)).to contain_exactly(cheap)
    expect(rule(match_policy: 'greater_than').apply(scope)).to contain_exactly(dear)
  end

  it 'compares in the rule currency when it names one' do
    allow(store).to receive(:supported_currencies_list).and_return([Money::Currency.find('USD'), Money::Currency.find('EUR')])
    Spree::Price.create!(variant: dear.default_variant, currency: 'EUR', amount: 10)

    expect(rule(preferred_currency: 'eur').apply(scope)).to contain_exactly(dear)
  end

  it 'ignores price list prices' do
    price_list = Spree::PriceList.create!(name: 'Price List 1', store: store)
    Spree::Price.create!(variant: dear.default_variant, currency: 'USD', amount: 1, price_list: price_list)

    expect(rule.apply(scope)).to contain_exactly(cheap)
  end

  it 'requires a decimal amount and a supported currency' do
    expect(rule(value: 'cheap')).not_to be_valid
    expect(rule(preferred_currency: 'XYZ')).not_to be_valid
    expect(rule(match_policy: 'is_equal_to')).not_to be_valid
  end
end
