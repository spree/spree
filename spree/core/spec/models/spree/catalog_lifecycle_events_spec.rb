require 'spec_helper'

RSpec.describe 'Collection and category lifecycle events', events: true do
  use_record_fixtures :catalog

  let(:store) { @default_store }

  before { Spree::Events.reset! }
  after { Spree::Events.reset! }

  def events_named(*names)
    published = []
    names.each do |name|
      Spree::Events.subscribe(name, async: false) { |event| published << [event.name, event.payload['id']] }
    end
    Spree::Events.activate!
    yield
    published
  end

  describe Spree::Collection do
    let(:names) { %w[collection.created collection.updated collection.deleted] }

    it 'announces when a collection is created, changed and deleted' do
      collection = nil
      published = events_named(*names) do
        collection = Spree::Collection.create!(name: "Collection #{SecureRandom.hex(3)}", store: store, automatic: false)
        collection.update!(name: 'Summer picks')
        collection.destroy!
      end

      expect(published).to eq([
        ['collection.created', collection.prefixed_id],
        ['collection.updated', collection.prefixed_id],
        ['collection.deleted', collection.prefixed_id]
      ])
    end

    it 'does not announce an update when a product joins it' do
      collection = Spree::Collection.create!(name: 'Collection 2', store: store, automatic: false)
      product = spree_products(:shirt)

      published = events_named('collection.updated') { product.update!(collection_ids: [collection.id]) }

      expect(published).to be_empty
    end
  end

  describe Spree::Category do
    let(:names) { %w[category.created category.updated category.deleted] }

    it 'announces when a category is created, changed and deleted' do
      category = nil
      published = events_named(*names) do
        category = Spree::Category.create!(name: "Category #{SecureRandom.hex(3)}", store: store)
        category.update!(name: 'Outerwear')
        category.destroy!
      end

      expect(published).to eq([
        ['category.created', category.prefixed_id],
        ['category.updated', category.prefixed_id],
        ['category.deleted', category.prefixed_id]
      ])
    end
  end
end
