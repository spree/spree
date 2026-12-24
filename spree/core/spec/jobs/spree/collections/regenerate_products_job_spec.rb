require 'spec_helper'

RSpec.describe Spree::Collections::RegenerateProductsJob do
  use_record_fixtures

  let(:other_store) { spree_stores(:other) }
  let!(:collection) do
    Spree::Collection.create!(
      name: 'Automatic Collection 1',
      automatic: true,
      rules_match_policy: 'all',
      store: other_store
    )
  end

  before do
    Spree::CollectionRules::Tag.create!(match_policy: 'is_equal_to', collection: collection, value: 'sale')
    allow(Spree::Current).to receive(:with_store).and_call_original
  end

  it 'regenerates the collection inside its own store' do
    described_class.perform_now(collection.id)

    expect(Spree::Current).to have_received(:with_store).with(other_store)
  end

  it 'still runs inside the store once it was soft-deleted' do
    other_store.update_column(:deleted_at, Time.current)

    expect { described_class.perform_now(collection.id) }.not_to raise_error

    expect(Spree::Current).to have_received(:with_store).with(Spree::Store.with_deleted.find(other_store.id))
  end

  it 'does nothing for a collection that is gone' do
    described_class.perform_now(0)

    expect(Spree::Current).not_to have_received(:with_store)
  end
end
