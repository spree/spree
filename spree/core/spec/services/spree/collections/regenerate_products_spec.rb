require 'spec_helper'

module Spree
  RSpec.describe Collections::RegenerateProducts do
    use_record_fixtures

    let(:store) { @default_store }
    let(:tag) { ActsAsTaggableOn::Tag.create(name: 'sale') }
    let!(:matching_product) { spree_products(:shirt).tap { |product| product.update!(tags: [tag]) } }
    let!(:other_product) { spree_products(:cap) }
    let!(:collection) do
      Spree::Collection.create!(
        name: 'Automatic Collection 1',
        automatic: true,
        rules_match_policy: 'all',
        store: store
      )
    end
    let!(:rule) { Spree::CollectionRules::Tag.create!(match_policy: 'is_equal_to', collection: collection, value: 'sale') }

    subject { described_class.call(collection: collection) }

    def events_named(*names)
      published = []
      names.each { |name| Spree::Events.subscribe(name, async: false) { |event| published << event } }
      Spree::Events.activate!
      yield
      published
    end

    def sources
      collection.product_collections.order(:position).pluck(:product_id, :source)
    end

    it 'materializes membership from the rules as rule rows' do
      subject
      expect(sources).to eq([[matching_product.id, 'rule']])
    end

    it 'maintains the products_count counter cache' do
      subject
      expect(collection.reload.products_count).to eq(1)
    end

    it 'removes rule rows the rules no longer match' do
      Spree::ProductCollection.create!(source: 'rule', collection: collection, product: other_product, position: 1)

      described_class.call(collection: collection)

      expect(collection.reload.products).to contain_exactly(matching_product)
    end

    it 'keeps hand-picked rows the rules do not match' do
      Spree::ProductCollection.create!(source: 'manual', collection: collection, product: other_product, position: 1)

      described_class.call(collection: collection)

      expect(sources).to eq([[other_product.id, 'manual'], [matching_product.id, 'rule']])
    end

    it 'keeps the positions of surviving rows and closes gaps' do
      stale = spree_products(:belt)
      Spree::ProductCollection.create!(source: 'rule', collection: collection, product: stale, position: 1)
      Spree::ProductCollection.create!(source: 'manual', collection: collection, product: other_product, position: 2)

      described_class.call(collection: collection)

      expect(collection.product_collections.order(:position).pluck(:product_id, :position)).
        to eq([[other_product.id, 1], [matching_product.id, 2]])
    end

    it 'removes a rule row whose product was excluded meanwhile' do
      described_class.call(collection: collection)
      # Inserted without callbacks: an exclusion made while a regeneration was running.
      Spree::CollectionExclusion.insert_all([{ collection_id: collection.id, product_id: matching_product.id,
                                               created_at: Time.current, updated_at: Time.current }])

      described_class.call(collection: collection)

      expect(collection.reload.products).to be_empty
    end

    it 'does nothing for a collection whose store was soft-deleted' do
      other_store = spree_stores(:other)
      orphaned = Spree::Collection.create!(
        name: 'Automatic Collection 2',
        automatic: true,
        rules_match_policy: 'all',
        store: other_store
      )
      Spree::CollectionRules::Tag.create!(match_policy: 'is_equal_to', collection: orphaned, value: 'sale')
      other_store.update_column(:deleted_at, Time.current)

      expect { described_class.call(collection: Spree::Collection.find(orphaned.id)) }.not_to raise_error
      expect(Spree::ProductCollection.where(collection_id: orphaned.id)).to be_empty
    end

    it 'still removes the rule rows of a collection whose last rule went after its store was soft-deleted' do
      other_store = spree_stores(:other)
      orphaned = Spree::Collection.create!(
        name: 'Automatic Collection 3',
        automatic: true,
        rules_match_policy: 'all',
        store: other_store
      )
      product = Spree::Product.create!(
        name: 'Product 1',
        sku: 'PRODUCT-1',
        status: 'active',
        prices: [{ currency: 'USD', amount: 19.99 }],
        store: other_store
      )
      Spree::ProductCollection.create!(source: 'rule', collection: orphaned, product: product, position: 1)
      orphaned.update_columns(automatic: false)
      other_store.update_column(:deleted_at, Time.current)

      described_class.call(collection: Spree::Collection.find(orphaned.id))

      expect(Spree::ProductCollection.where(collection_id: orphaned.id)).to be_empty
    end

    it 'writes nothing when membership already matches the rules' do
      described_class.call(collection: collection)

      expect { described_class.call(collection: collection) }.not_to(change { collection.reload.updated_at })
    end

    context 'narrowed to some products' do
      let!(:untouched) { spree_products(:belt).tap { |product| product.update!(tags: [tag]) } }

      it 'adds and removes only their rule rows' do
        Spree::ProductCollection.create!(source: 'rule', collection: collection, product: other_product, position: 1)
        stale = spree_products(:scarf)
        Spree::ProductCollection.create!(source: 'rule', collection: collection, product: stale, position: 2)

        described_class.call(collection: collection, product_ids: [matching_product.id, other_product.id])

        expect(collection.reload.products).to contain_exactly(matching_product, stale)
      end
    end

    it 'appends in batches without skipping a position' do
      stub_const("#{described_class}::INSERT_BATCH_SIZE", 2)
      Array.new(4) { Spree::Product.create!(name: "Product #{SecureRandom.hex(3)}", sku: "PRODUCT-#{SecureRandom.hex(3)}", status: 'active', prices: [{ currency: 'USD', amount: 19.99 }], tags: [tag]) }

      described_class.call(collection: collection)

      expect(collection.product_collections.order(:position).pluck(:position)).to eq((1..5).to_a)
    end

    it 'leaves excluded products out' do
      Spree::CollectionExclusion.create!(collection: collection, product: matching_product)

      described_class.call(collection: collection)

      expect(collection.reload.products).to be_empty
    end

    it 'leaves rules inert on a collection that was manual before 6.1' do
      collection.update_columns(automatic: false)

      subject

      expect(collection.reload.products).to be_empty
    end

    context 'with memberships from before 6.1' do
      before do
        Spree::ProductCollection.create!(
          source: 'manual',
          collection: collection,
          product: other_product,
          position: 1
        ).update_columns(source: nil)
      end

      it 'treats them as rule rows on an automatic collection' do
        described_class.call(collection: collection)

        expect(sources).to eq([[matching_product.id, 'rule']])
      end

      it 'treats them as hand-picked on a collection that was manual' do
        collection.update_columns(automatic: false)

        described_class.call(collection: collection)

        expect(sources).to eq([[other_product.id, 'manual']])
      end
    end

    context 'when the last rule is gone' do
      before do
        described_class.call(collection: collection)
        Spree::ProductCollection.create!(source: 'manual', collection: collection, product: other_product, position: 2)
        rule.destroy!
      end

      it 'removes the rule rows, keeps the hand-picked ones and stops being automatic' do
        described_class.call(collection: collection.reload)

        expect(sources).to eq([[other_product.id, 'manual']])
        expect(collection.reload).not_to be_automatic
      end
    end

    context 'events', events: true do
      before { Spree::Events.reset! }
      after { Spree::Events.reset! }

      it 'announces a product that newly matches' do
        subject
        newcomer = spree_products(:belt).tap { |product| product.update!(tags: [tag]) }

        published = events_named('product_collection.created', 'product_collection.deleted') do
          described_class.call(collection: collection)
        end

        expect(published.map(&:name)).to eq(['product_collection.created'])
        expect(published.first.payload['id']).to eq(
          Spree::ProductCollection.find_by(collection_id: collection.id, product_id: newcomer.id).prefixed_id
        )
      end

      it 'says nothing when a re-run changes no membership' do
        subject

        published = events_named('product_collection.created', 'product_collection.deleted') do
          described_class.call(collection: collection)
        end

        expect(published).to be_empty
      end

      it 'announces a product that stopped matching' do
        subject
        matching_product.tag_list.remove('sale')
        matching_product.save!

        published = events_named('product_collection.created', 'product_collection.deleted') do
          described_class.call(collection: collection)
        end

        expect(published.map(&:name)).to eq(['product_collection.deleted'])
      end
    end

    describe 'the ids of memberships that survive' do
      let!(:second_product) { spree_products(:belt).tap { |product| product.update!(tags: [tag]) } }

      it 'keeps them across a run that changes nothing' do
        subject
        before = collection.product_collections.order(:product_id).pluck(:product_id, :id)

        described_class.call(collection: collection)

        expect(collection.product_collections.order(:product_id).pluck(:product_id, :id)).to eq(before)
      end

      it 'keeps the survivor when another product drops out' do
        subject
        survivor = collection.product_collections.find_by(product_id: second_product.id)

        matching_product.tag_list.remove('sale')
        matching_product.save!
        described_class.call(collection: collection)

        expect(collection.product_collections.pluck(:id)).to eq([survivor.id])
      end

      it 'closes the gap the removal leaves in the positions' do
        subject
        matching_product.tag_list.remove('sale')
        matching_product.save!

        described_class.call(collection: collection)

        expect(collection.product_collections.order(:position).pluck(:position)).to eq([1])
      end
    end
  end
end
