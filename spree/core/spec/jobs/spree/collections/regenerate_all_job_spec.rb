require 'spec_helper'

RSpec.describe Spree::Collections::RegenerateAllJob do
  use_record_fixtures

  let(:store) { @default_store }
  let!(:collection) do
    Spree::Collection.create!(
      name: 'Automatic Collection 1',
      automatic: true,
      rules_match_policy: 'all',
      store: store
    )
  end

  before { Spree::CollectionRules::Tag.create!(match_policy: 'is_equal_to', collection: collection, value: 'sale') }

  it 'brings every collection with rules back in step with them' do
    product = spree_products(:shirt)
    # Written past the callbacks, as an import or a script would.
    ActsAsTaggableOn::Tagging.create!(tag: ActsAsTaggableOn::Tag.find_or_create_by!(name: 'sale'), taggable: product, context: 'tags')

    described_class.perform_now

    expect(collection.reload.products).to contain_exactly(product)
  end

  context 'when a store was soft-deleted' do
    let(:deleted_store) { spree_stores(:other) }
    let!(:orphaned) do
      Spree::Collection.create!(
        name: 'Automatic Collection 2',
        automatic: true,
        rules_match_policy: 'all',
        store: deleted_store
      )
    end

    before do
      Spree::CollectionRules::Tag.create!(match_policy: 'is_equal_to', collection: orphaned, value: 'sale')
      deleted_store.update_column(:deleted_at, Time.current)
    end

    it 'skips its collections and still regenerates the live ones' do
      product = spree_products(:shirt).tap { |product| product.update!(tags: [ActsAsTaggableOn::Tag.find_or_create_by!(name: 'sale')]) }

      expect { described_class.perform_now }.not_to raise_error

      expect(collection.reload.products).to contain_exactly(product)
      expect(Spree::ProductCollection.where(collection_id: orphaned.id)).to be_empty
    end
  end
end
