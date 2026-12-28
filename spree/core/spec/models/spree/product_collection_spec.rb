require 'spec_helper'

RSpec.describe Spree::ProductCollection, type: :model do
  use_record_fixtures :catalog

  let(:store) { @default_store }
  let(:collection) { Spree::Collection.create!(name: 'Collection 1', store: store) }
  let(:product) { spree_products(:shirt) }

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
