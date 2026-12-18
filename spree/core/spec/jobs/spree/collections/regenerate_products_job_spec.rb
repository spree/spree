require 'spec_helper'

RSpec.describe Spree::Collections::RegenerateProductsJob do
  let(:other_store) { create(:store) }
  let!(:collection) { create(:automatic_collection, store: other_store) }

  before { create(:tag_collection_rule, :is_equal_to, collection: collection, value: 'sale') }

  it 'regenerates the collection inside its own store' do
    stores = []
    allow(Spree::Collections::RegenerateProducts).to receive(:call) { stores << Spree::Current.store }

    described_class.perform_now(collection.id)

    expect(stores).to eq([other_store])
  end

  it 'still runs inside the store once it was soft-deleted' do
    other_store.update_column(:deleted_at, Time.current)
    stores = []
    allow(Spree::Collections::RegenerateProducts).to receive(:call) { stores << Spree::Current.store }

    described_class.perform_now(collection.id)

    expect(stores).to eq([Spree::Store.with_deleted.find(other_store.id)])
  end

  it 'does nothing for a collection that is gone' do
    allow(Spree::Collections::RegenerateProducts).to receive(:call)

    described_class.perform_now(0)

    expect(Spree::Collections::RegenerateProducts).not_to have_received(:call)
  end
end
