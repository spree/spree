require 'spec_helper'

module Spree
  RSpec.describe Collections::AddProducts do
    use_record_fixtures :catalog

    let(:store) { @default_store }
    let!(:collection) { Spree::Collection.create!(name: 'Collection 1', store: store) }
    let!(:products) { [spree_products(:shirt), spree_products(:cap)] }

    def events_named(name)
      published = []
      Spree::Events.subscribe(name, async: false) { |event| published << event }
      Spree::Events.activate!
      yield
      published
    end

    it 'adds products to the collection with sequential positions' do
      described_class.call(collections: [collection], products: products)

      expect(collection.reload.products).to match_array(products)
      expect(collection.product_collections.order(:position).pluck(:position)).to eq([1, 2])
    end

    it 'marks the rows hand-picked' do
      described_class.call(collections: [collection], products: products)

      expect(collection.product_collections.pluck(:source).uniq).to eq(['manual'])
    end

    it 'turns a rule membership into a hand-pick in place' do
      Spree::ProductCollection.create!(source: 'rule', collection: collection, product: products.first, position: 1)

      described_class.call(collections: [collection], products: [products.first])

      expect(collection.product_collections.pluck(:source, :position)).to eq([['manual', 1]])
    end

    it 'lifts an exclusion, since adding is the later act' do
      Spree::CollectionExclusion.create!(collection: collection, product: products.first)

      described_class.call(collections: [collection], products: [products.first])

      expect(collection.exclusions.reload).to be_empty
      expect(collection.reload.products).to include(products.first)
    end

    it 'maintains counter caches' do
      described_class.call(collections: [collection], products: products)

      expect(collection.reload.products_count).to eq(2)
      expect(products.first.reload.collections_count).to eq(1)
    end

    it 'returns early when either side is blank' do
      expect { described_class.call(collections: [], products: products) }.not_to change { Spree::ProductCollection.count }
    end

    context 'events', events: true do
      before { Spree::Events.reset! }
      after { Spree::Events.reset! }

      it 'publishes product_collection.created once per new membership' do
        published = events_named('product_collection.created') do
          described_class.call(collections: [collection], products: products)
        end

        expect(published.size).to eq(products.size)
      end

      it 'says nothing about a membership that was already there' do
        described_class.call(collections: [collection], products: products)

        published = events_named('product_collection.created') do
          described_class.call(collections: [collection], products: [products.first])
        end

        expect(published).to be_empty
      end
    end
  end
end
