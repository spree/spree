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
end
