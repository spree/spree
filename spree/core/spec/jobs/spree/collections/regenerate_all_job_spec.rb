require 'spec_helper'

RSpec.describe Spree::Collections::RegenerateAllJob do
  let(:store) { @default_store }
  let!(:collection) { create(:automatic_collection, store: store) }

  before { create(:tag_collection_rule, :is_equal_to, collection: collection, value: 'sale') }

  it 'brings every collection with rules back in step with them' do
    product = create(:product, store: store)
    # Written past the callbacks, as an import or a script would.
    ActsAsTaggableOn::Tagging.create!(tag: ActsAsTaggableOn::Tag.find_or_create_by!(name: 'sale'), taggable: product, context: 'tags')

    described_class.perform_now

    expect(collection.reload.products).to contain_exactly(product)
  end

  context 'when a store was soft-deleted' do
    let(:deleted_store) { create(:store) }
    let!(:orphaned) { create(:automatic_collection, store: deleted_store) }

    before do
      create(:tag_collection_rule, :is_equal_to, collection: orphaned, value: 'sale')
      deleted_store.update_column(:deleted_at, Time.current)
    end

    it 'skips its collections and still regenerates the live ones' do
      product = create(:product, store: store, tags: [ActsAsTaggableOn::Tag.find_or_create_by!(name: 'sale')])

      expect { described_class.perform_now }.not_to raise_error

      expect(collection.reload.products).to contain_exactly(product)
      expect(Spree::ProductCollection.where(collection_id: orphaned.id)).to be_empty
    end
  end
end
