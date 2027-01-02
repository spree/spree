require 'spec_helper'

RSpec.describe Spree::CollectionRules::ProductType, type: :model do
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
  let(:shoes) { Spree::ProductType.create!(name: 'Baseball Cap 1', store: store) }
  let!(:shoe) { spree_products(:shirt).tap { |product| product.update!(product_type: shoes) } }
  let!(:untyped) { spree_products(:cap) }
  let(:scope) { store.products.where(id: [shoe.id, untyped.id]) }

  def rule(**attributes)
    described_class.new(match_policy: 'is_equal_to', collection: collection, value: shoes.prefixed_id, **attributes)
  end

  it 'matches products of the type, or every other product when negated' do
    expect(rule.apply(scope)).to contain_exactly(shoe)
    expect(rule(match_policy: 'is_not_equal_to').apply(scope)).to contain_exactly(untyped)
  end

  it 'refuses another model prefixed id' do
    expect(rule(value: shoe.prefixed_id)).not_to be_valid
  end
end
