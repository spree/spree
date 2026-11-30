require 'spec_helper'

RSpec.describe Spree::ProductCollection, type: :model do
  let(:store) { @default_store }
  let(:collection) { create(:collection, store: store) }
  let(:product) { create(:product, store: store) }

  describe 'uniqueness' do
    it 'cannot link the same product to the same collection twice' do
      create(:product_collection, collection: collection, product: product)

      expect {
        create(:product_collection, collection: collection, product: product)
      }.to raise_error(ActiveRecord::RecordInvalid)
    end
  end

  describe 'counter caches' do
    it 'maintains products_count on the collection' do
      expect {
        create(:product_collection, collection: collection, product: product)
      }.to change { collection.reload.products_count }.from(0).to(1)
    end

    it 'maintains collections_count on the product' do
      expect {
        create(:product_collection, collection: collection, product: product)
      }.to change { product.reload.collections_count }.from(0).to(1)
    end

    it 'decrements both counters on destroy' do
      product_collection = create(:product_collection, collection: collection, product: product)

      expect { product_collection.destroy }.to change { collection.reload.products_count }.from(1).to(0).
        and change { product.reload.collections_count }.from(1).to(0)
    end
  end

  describe '.repack_positions' do
    it 'renumbers from 1 in the current order, each collection on its own' do
      other = create(:collection)
      rows = create_list(:product, 3).each_with_index.map do |member, index|
        create(:product_collection, collection: collection, product: member, position: (index + 1) * 10)
      end
      elsewhere = create(:product_collection, collection: other, product: product, position: 7)

      described_class.repack_positions([collection.id, other.id])

      expect(rows.map { |row| row.reload.position }).to eq([1, 2, 3])
      expect(elsewhere.reload.position).to eq(1)
    end
  end
end
