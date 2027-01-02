require 'spec_helper'

RSpec.describe Spree::ProductCollection, 'lifecycle events', events: true do
  use_record_fixtures :catalog

  include ActiveJob::TestHelper

  let(:store) { @default_store }
  let(:product) { spree_products(:shirt) }
  let!(:first) { Spree::Collection.create!(name: 'Collection 1', store: store, automatic: false) }
  let!(:second) { Spree::Collection.create!(name: 'Collection 2', store: store, automatic: false) }

  before { Spree::Events.reset! }
  after { Spree::Events.reset! }

  def deleted_events
    published = []
    Spree::Events.subscribe('product_collection.deleted', async: false) { |event| published << event }
    Spree::Events.activate!
    yield
    published
  end

  describe 'removal through collection_ids=' do
    before { product.update!(collection_ids: [first.id, second.id]) }

    it 'announces a collection dropped by replacing the list' do
      published = deleted_events { product.update!(collection_ids: [first.id]) }

      expect(published.size).to eq(1)
      expect(product.reload.collection_ids).to eq([first.id])
    end

    it 'announces every collection dropped by clearing the list' do
      published = deleted_events { product.update!(collection_ids: []) }

      expect(published.size).to eq(2)
      expect(product.reload.collection_ids).to be_empty
    end

    it 'unlinks the collections rather than deleting them' do
      product.update!(collection_ids: [])

      expect(Spree::Collection.where(id: [first.id, second.id]).count).to eq(2)
    end
  end

  describe 'addition through collection_ids' do
    it 'announces each collection added' do
      published = []
      Spree::Events.subscribe('product_collection.created', async: false) { |event| published << event }
      Spree::Events.activate!

      product.update!(collection_ids: [first.id, second.id])

      expect(published.size).to eq(2)
    end
  end

  it 'announces every membership the product takes with it' do
    product.update!(collection_ids: [first.id])

    published = []
    Spree::Events.subscribe('product_collection.deleted', async: false) { |event| published << event }
    Spree::Events.activate!
    perform_enqueued_jobs { product.destroy }

    expect(published.size).to eq(1)
  end
end
