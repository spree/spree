require 'spec_helper'

RSpec.describe Spree::CollectionRules::Category, type: :model do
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
  let(:parent) { Spree::Category.create!(name: 'Category 1', store: store) }
  let(:child) { Spree::Category.create!(name: 'Category 2', store: store, parent: parent) }
  let!(:in_parent) { spree_products(:shirt).tap { |product| product.update!(categories: [parent]) } }
  let!(:in_child) { spree_products(:cap).tap { |product| product.update!(categories: [child]) } }
  let!(:elsewhere) { spree_products(:belt) }
  let(:scope) { store.products.where(id: [in_parent.id, in_child.id, elsewhere.id]) }

  def rule(**attributes)
    described_class.new(match_policy: 'is_equal_to', collection: collection, value: parent.prefixed_id, **attributes)
  end

  it 'stores the raw id and reads back the prefixed one' do
    expect(rule.value).to eq(parent.id.to_s)
    expect(rule.api_value).to eq(parent.prefixed_id)
  end

  it 'matches the category only by default' do
    expect(rule.apply(scope)).to contain_exactly(in_parent)
  end

  it 'matches subcategories when asked' do
    expect(rule(preferred_include_descendants: true).apply(scope)).to contain_exactly(in_parent, in_child)
  end

  it 'matches everything when negating a category that no longer exists' do
    negated = rule(match_policy: 'is_not_equal_to')
    parent.destroy!

    expect(negated.apply(scope)).to contain_exactly(in_parent, in_child, elsewhere)
  end

  it 'negates' do
    expect(rule(match_policy: 'is_not_equal_to').apply(scope)).to contain_exactly(in_child, elsewhere)
  end

  it 'refuses a category of another store' do
    foreign = Spree::Category.create!(name: 'Category 3', store: spree_stores(:other))

    expect(rule(value: foreign.prefixed_id)).not_to be_valid
  end

  it 'refuses relations it does not support' do
    expect(rule(match_policy: 'contains')).not_to be_valid
  end
end
