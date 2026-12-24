require 'spec_helper'

RSpec.describe Spree::CollectionRules::Tag, type: :model do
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

  # #apply covers each tag match policy directly (build, not create, to bypass the
  # regeneration callback and the value/match_policy validations for the else branch).
  describe '#apply' do
    let!(:sale) { spree_products(:shirt).tap { |product| product.update!(tag_list: 'sale') } }
    let!(:new_arrival) { spree_products(:cap).tap { |product| product.update!(tag_list: 'new') } }
    let!(:both) { spree_products(:belt).tap { |product| product.update!(tag_list: 'sale, new') } }
    let(:scope) { store.products.where(id: [sale.id, new_arrival.id, both.id]) }

    def tag_rule(match_policy)
      Spree::CollectionRules::Tag.new(collection: collection, value: 'sale', match_policy: match_policy)
    end

    it 'is_equal_to matches products carrying the tag' do
      expect(tag_rule('is_equal_to').apply(scope)).to contain_exactly(sale, both)
    end

    it 'is_not_equal_to excludes products carrying the tag' do
      expect(tag_rule('is_not_equal_to').apply(scope)).to contain_exactly(new_arrival)
    end

    it 'contains matches products carrying any of the tag' do
      expect(tag_rule('contains').apply(scope)).to contain_exactly(sale, both)
    end

    it 'does_not_contain excludes products carrying any of the tag' do
      expect(tag_rule('does_not_contain').apply(scope)).to contain_exactly(new_arrival)
    end

    it 'ignores product labels' do
      labelled = spree_products(:scarf).tap { |product| product.update!(label_list: 'sale') }
      labelled_scope = store.products.where(id: [sale.id, labelled.id])

      expect(tag_rule('is_equal_to').apply(labelled_scope)).to contain_exactly(sale)
      expect(tag_rule('does_not_contain').apply(labelled_scope)).to contain_exactly(labelled)
    end

    it 'returns the scope unchanged for an unknown match policy' do
      expect(tag_rule('bogus').apply(scope)).to contain_exactly(sale, new_arrival, both)
    end
  end
end
