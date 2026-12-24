require 'spec_helper'

RSpec.describe Spree::CollectionExclusion, type: :model do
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
  let(:product) { spree_products(:shirt) }

  it 'removes the membership the rules made' do
    Spree::ProductCollection.create!(collection: collection, product: product, source: 'rule')

    Spree::CollectionExclusion.create!(collection: collection, product: product)

    expect(collection.reload.products).to be_empty
    expect(collection.products_count).to eq(0)
  end

  it 'refuses a hand-picked product and leaves it in the collection' do
    Spree::ProductCollection.create!(collection: collection, product: product, source: 'manual')

    exclusion = Spree::CollectionExclusion.new(collection: collection, product: product)

    expect(exclusion).not_to be_valid
    expect(exclusion.errors.details[:product]).to include(error: :hand_picked)
    expect(collection.reload.products).to contain_exactly(product)
  end

  it 'regenerates the collection when lifted' do
    Spree::CollectionRules::Tag.create!(collection: collection, value: 'sale')
    exclusion = Spree::CollectionExclusion.create!(collection: collection, product: product)

    expect { exclusion.destroy! }.to have_enqueued_job(Spree::Collections::RegenerateProductsJob).with(collection.id)
  end

  it 'refuses a product of another store' do
    foreign = Spree::Product.create!(
      name: 'Product 1',
      sku: 'PRODUCT-1',
      status: 'active',
      prices: [{ currency: 'USD', amount: 19.99 }],
      store: spree_stores(:other)
    )

    expect(Spree::CollectionExclusion.new(collection: collection, product: foreign)).not_to be_valid
  end
end
