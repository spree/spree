require 'spec_helper'

RSpec.describe Spree::ProductCollection, type: :model do
  use_record_fixtures :catalog

  let(:store) { @default_store }
  let(:collection) { Spree::Collection.create!(name: 'Collection 1', store: store) }
  let(:product) { spree_products(:shirt) }

  describe 'uniqueness' do
    it 'cannot link the same product to the same collection twice' do
      Spree::ProductCollection.create!(source: 'manual', collection: collection, product: product)

      expect {
        Spree::ProductCollection.create!(source: 'manual', collection: collection, product: product)
      }.to raise_error(ActiveRecord::RecordInvalid)
    end
  end

  describe 'counter caches' do
    it 'maintains products_count on the collection' do
      expect {
        Spree::ProductCollection.create!(source: 'manual', collection: collection, product: product)
      }.to change { collection.reload.products_count }.from(0).to(1)
    end

    it 'maintains collections_count on the product' do
      expect {
        Spree::ProductCollection.create!(source: 'manual', collection: collection, product: product)
      }.to change { product.reload.collections_count }.from(0).to(1)
    end

    it 'decrements both counters on destroy' do
      product_collection = Spree::ProductCollection.create!(source: 'manual', collection: collection, product: product)

      expect { product_collection.destroy }.to change { collection.reload.products_count }.from(1).to(0).
        and change { product.reload.collections_count }.from(1).to(0)
    end
  end

  describe '.repack_positions' do
    it 'renumbers from 1 in the current order, each collection on its own' do
      other = Spree::Collection.create!(name: 'Collection 2')
      rows = [spree_products(:cap), spree_products(:belt), spree_products(:scarf)].each_with_index.map do |member, index|
        Spree::ProductCollection.create!(source: 'manual', collection: collection, product: member, position: (index + 1) * 10)
      end
      elsewhere = Spree::ProductCollection.create!(source: 'manual', collection: other, product: product, position: 7)

      described_class.repack_positions([collection.id, other.id])

      expect(rows.map { |row| row.reload.position }).to eq([1, 2, 3])
      expect(elsewhere.reload.position).to eq(1)
    end
  end
end
