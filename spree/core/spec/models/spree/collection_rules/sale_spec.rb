require 'spec_helper'

RSpec.describe Spree::CollectionRules::Sale, type: :model do
  let(:store) { @default_store }
  let(:collection) { create(:automatic_collection, store: store) }

  describe '#apply' do
    let!(:on_sale) { create(:product, price: 10, compare_at_price: 12) }
    let!(:regular) { create(:product, price: 10) }
    let(:scope) { store.products.where(id: [on_sale.id, regular.id]) }

    it 'matches the products on sale, or the ones that are not' do
      expect(build(:sale_collection_rule, :is_equal_to, collection: collection).apply(scope)).to contain_exactly(on_sale)
      expect(build(:sale_collection_rule, :is_not_equal_to, collection: collection).apply(scope)).to contain_exactly(regular)
    end

    it 'reads the rule currency rather than the store default' do
      eur_sale = create(:product, price: 10)
      create(:price, variant: eur_sale.default_variant, currency: 'EUR', amount: 8, compare_at_amount: 9)
      rule = build(:sale_collection_rule, :is_equal_to, collection: collection, preferred_currency: 'EUR')

      expect(rule.apply(store.products)).to contain_exactly(eur_sale)
    end
  end

  it 'needs no value' do
    expect(build(:sale_collection_rule, :is_equal_to, collection: collection, value: nil)).to be_valid
  end

  it 'keeps the relations 6.0 also accepted working, under their names now' do
    rule = build(:sale_collection_rule, collection: collection, match_policy: 'does_not_contain')

    expect(rule).to be_valid
    expect(rule.match_policy).to eq('is_not_equal_to')
    expect(build(:sale_collection_rule, collection: collection, match_policy: 'starts_with')).not_to be_valid
  end
end
