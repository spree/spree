require 'spec_helper'

RSpec.describe Spree::CollectionRules::Title, type: :model do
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
  let!(:shirt) { spree_products(:shirt).tap { |product| product.update!(name: 'Linen Shirt') } }
  let!(:jacket) { spree_products(:cap).tap { |product| product.update!(name: 'Shirt Jacket') } }
  let!(:percent) { spree_products(:belt).tap { |product| product.update!(name: '100% Wool') } }
  let(:scope) { store.products.where(id: [shirt.id, jacket.id, percent.id]) }

  def matches(policy, value)
    described_class.new(collection: collection, match_policy: policy, value: value).apply(scope)
  end

  it 'compares the name case-insensitively' do
    expect(matches('contains', 'shirt')).to contain_exactly(shirt, jacket)
    expect(matches('starts_with', 'shirt')).to contain_exactly(jacket)
    expect(matches('ends_with', 'SHIRT')).to contain_exactly(shirt)
    expect(matches('is_equal_to', 'linen shirt')).to contain_exactly(shirt)
    expect(matches('does_not_contain', 'shirt')).to contain_exactly(percent)
  end

  it 'treats wildcard characters as text' do
    expect(matches('contains', '%')).to contain_exactly(percent)
  end
end
