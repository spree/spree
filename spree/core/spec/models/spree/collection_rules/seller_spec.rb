require 'spec_helper'

RSpec.describe Spree::CollectionRules::Seller, type: :model do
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
  let(:seller) { spree_sellers(:northwind) }
  let!(:listed) { spree_products(:shirt).tap { |product| product.update!(seller: seller) } }
  let!(:operator_product) { spree_products(:cap) }
  let(:scope) { store.products.where(id: [listed.id, operator_product.id]) }

  it 'matches the seller products, or the others when negated' do
    rule = Spree::CollectionRules::Seller.new(match_policy: 'is_equal_to', collection: collection, value: seller.prefixed_id)

    expect(rule.apply(scope)).to contain_exactly(listed)
    rule.match_policy = 'is_not_equal_to'
    expect(rule.apply(scope)).to contain_exactly(operator_product)
  end
end
