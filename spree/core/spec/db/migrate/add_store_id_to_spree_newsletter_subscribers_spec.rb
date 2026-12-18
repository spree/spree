require 'spec_helper'

# A database upgraded from an earlier release can hold more than one store
# flagged default. The backfill must pick the same one Spree::Store.default does.
RSpec.describe 'AddStoreIdToSpreeNewsletterSubscribers migration' do
  let(:migration) do
    require Spree::Core::Engine.root.join(
      'db', 'migrate', '20260515000001_add_store_id_to_spree_newsletter_subscribers.rb'
    )
    AddStoreIdToSpreeNewsletterSubscribers.new
  end

  let!(:store) { Spree::Store.default }
  # Created later, so it has the higher id, but backdated to be the oldest.
  let!(:oldest_store) { create(:store) }

  before do
    store.update_columns(created_at: 1.year.ago)
    oldest_store.update_columns(default: true, created_at: 2.years.ago)
  end

  describe '#default_store_id' do
    it 'picks the oldest default store, like Spree::Store.default' do
      expect(migration.send(:default_store_id)).to eq(oldest_store.id)
      expect(migration.send(:default_store_id)).to eq(Spree::Store.default.id)
    end

    it 'breaks a created_at tie by id' do
      oldest_store.update_columns(created_at: store.created_at)

      expect(migration.send(:default_store_id)).to eq(store.id)
    end

    it 'skips a deleted default store' do
      oldest_store.update_columns(deleted_at: Time.current)

      expect(migration.send(:default_store_id)).to eq(store.id)
    end

    it 'skips a store not flagged default' do
      oldest_store.update_columns(default: false)

      expect(migration.send(:default_store_id)).to eq(store.id)
    end
  end
end
