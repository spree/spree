require 'spec_helper'

module Spree
  RSpec.describe Products::AutoMatchCollections do
    use_record_fixtures :catalog

    let(:store) { @default_store }
    let!(:collection) do
      Spree::Collection.create!(
        name: 'Automatic Collection 1',
        automatic: true,
        rules_match_policy: 'all',
        store: store
      )
    end
    let!(:rule) { Spree::CollectionRules::Tag.create!(match_policy: 'is_equal_to', collection: collection, value: 'sale') }

    def events_named(*names)
      published = []
      names.each { |name| Spree::Events.subscribe(name, async: false) { |event| published << event } }
      Spree::Events.activate!
      yield
      published
    end

    it 'adds a product that newly matches an automatic collection' do
      product = spree_products(:shirt)
      expect(collection.reload.products).not_to include(product)

      product.tag_list.add('sale')
      product.save!
      described_class.call(product: product)

      expect(collection.reload.products).to include(product)
    end

    it 'leaves a hand-picked membership alone when the rules stop matching' do
      product = spree_products(:shirt)
      Spree::ProductCollection.create!(source: 'manual', collection: collection, product: product)

      described_class.call(product: product)

      expect(collection.reload.products).to include(product)
    end

    it 'does not add an excluded product' do
      product = spree_products(:shirt).tap { |product| product.update!(tags: [ActsAsTaggableOn::Tag.create(name: 'sale')]) }
      Spree::CollectionExclusion.create!(collection: collection, product: product)

      described_class.call(product: product)

      expect(collection.reload.products).not_to include(product)
    end

    it 'removes a rule row left behind by an exclusion made meanwhile' do
      product = spree_products(:shirt).tap { |product| product.update!(tags: [ActsAsTaggableOn::Tag.create(name: 'sale')]) }
      Spree::ProductCollection.create!(source: 'rule', collection: collection, product: product)
      Spree::CollectionExclusion.insert_all([{ collection_id: collection.id, product_id: product.id,
                                               created_at: Time.current, updated_at: Time.current }])

      described_class.call(product: product)

      expect(collection.reload.products).not_to include(product)
    end

    it 'adds a matched product as a rule row at the end' do
      first = spree_products(:shirt)
      Spree::ProductCollection.create!(source: 'manual', collection: collection, product: first, position: 1)
      product = spree_products(:cap).tap { |product| product.update!(tags: [ActsAsTaggableOn::Tag.create(name: 'sale')]) }

      described_class.call(product: product)

      expect(Spree::ProductCollection.find_by(collection: collection, product: product)).to have_attributes(source: 'rule', position: 2)
    end

    it 'removes a product that no longer matches' do
      product = spree_products(:shirt).tap { |product| product.update!(tags: [ActsAsTaggableOn::Tag.create(name: 'sale')]) }
      described_class.call(product: product)
      expect(collection.reload.products).to include(product)

      product.tag_list.remove('sale')
      product.save!
      described_class.call(product: product)

      expect(collection.reload.products).not_to include(product)
    end

    it 'checks only the collections with a rule that reads what changed' do
      product = spree_products(:shirt).tap { |product| product.update!(tags: [ActsAsTaggableOn::Tag.create(name: 'sale')]) }

      described_class.call(product: product, changed: [:stock])
      expect(collection.reload.products).not_to include(product)

      described_class.call(product: product, changed: %w[tags])
      expect(collection.reload.products).to include(product)
    end

    it 'takes an archived product out of the collections its rules matched' do
      product = spree_products(:shirt).tap { |product| product.update!(tags: [ActsAsTaggableOn::Tag.create(name: 'sale')]) }
      described_class.call(product: product)

      product.update_columns(status: 'archived')
      described_class.call(product: product)

      expect(collection.reload.products).not_to include(product)
    end

    context 'events', events: true do
      before { Spree::Events.reset! }
      after { Spree::Events.reset! }

      it 'announces a membership it adds and one it removes' do
        product = spree_products(:shirt)
        product.tag_list.add('sale')
        product.save!

        added = events_named('product_collection.created') { described_class.call(product: product) }
        expect(added.size).to eq(1)

        product.tag_list.remove('sale')
        product.save!

        removed = events_named('product_collection.deleted') { described_class.call(product: product) }
        expect(removed.size).to eq(1)
      end

      it 'says nothing when nothing matched differently' do
        product = spree_products(:shirt)

        expect(events_named('product_collection.created', 'product_collection.deleted') do
          described_class.call(product: product)
        end).to be_empty
      end
    end
  end
end
