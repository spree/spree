require 'spec_helper'

RSpec.describe Spree::CollectionExclusion, type: :model do
  let(:store) { @default_store }
  let(:collection) { create(:automatic_collection, store: store) }
  let(:product) { create(:product, store: store) }

  it 'removes the membership the rules made' do
    create(:product_collection, collection: collection, product: product, source: 'rule')

    create(:collection_exclusion, collection: collection, product: product)

    expect(collection.reload.products).to be_empty
    expect(collection.products_count).to eq(0)
  end

  it 'refuses a hand-picked product and leaves it in the collection' do
    create(:product_collection, collection: collection, product: product, source: 'manual')

    exclusion = build(:collection_exclusion, collection: collection, product: product)

    expect(exclusion).not_to be_valid
    expect(exclusion.errors.details[:product]).to include(error: :hand_picked)
    expect(collection.reload.products).to contain_exactly(product)
  end

  it 'regenerates the collection when lifted' do
    create(:tag_collection_rule, collection: collection, value: 'sale')
    exclusion = create(:collection_exclusion, collection: collection, product: product)

    expect { exclusion.destroy! }.to have_enqueued_job(Spree::Collections::RegenerateProductsJob).with(collection.id)
  end

  it 'refuses a product of another store' do
    foreign = create(:product, store: create(:store))

    expect(build(:collection_exclusion, collection: collection, product: foreign)).not_to be_valid
  end
end
