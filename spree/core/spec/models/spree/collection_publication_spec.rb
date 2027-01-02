require 'spec_helper'

RSpec.describe Spree::CollectionPublication, type: :model do
  use_record_fixtures

  let(:store) { @default_store }
  let(:collection) { Spree::Collection.create!(name: 'Collection 1', store: store) }
  let(:channel) { store.default_channel }

  describe '.published' do
    it 'includes open windows and leaves out scheduled and ended ones' do
      live = Spree::CollectionPublication.create!(collection: collection, channel: channel)
      scheduled = Spree::CollectionPublication.create!(
        collection: Spree::Collection.create!(name: 'Collection 2'),
        channel: channel,
        published_at: 1.day.from_now
      )
      ended = Spree::CollectionPublication.create!(
        collection: Spree::Collection.create!(name: 'Collection 3'),
        channel: channel,
        published_at: 2.days.ago,
        unpublished_at: 1.day.ago
      )

      expect(described_class.published).to include(live)
      expect(described_class.published).not_to include(scheduled, ended)
    end
  end

  describe 'validations' do
    it 'refuses a channel of another store' do
      other_channel = Spree::Channel.create!(name: 'Channel 1', code: 'channel-1', store: spree_stores(:other))
      publication = Spree::CollectionPublication.new(collection: collection, channel: other_channel)

      expect(publication).not_to be_valid
      expect(publication.errors[:channel]).to be_present
    end

    it 'refuses a window that ends before it starts' do
      publication = Spree::CollectionPublication.new(
        collection: collection,
        channel: channel,
        published_at: 1.day.from_now,
        unpublished_at: 1.hour.from_now
      )

      expect(publication).not_to be_valid
    end
  end

  describe 'events' do
    it 'publishes collection.published and collection.unpublished with the channel' do
      allow(collection).to receive(:publish_event)
      publication = Spree::CollectionPublication.create!(collection: collection, channel: channel)
      publication.destroy!

      expect(collection).to have_received(:publish_event).with('collection.published', nil, { channel_id: channel.prefixed_id })
      expect(collection).to have_received(:publish_event).with('collection.unpublished', nil, { channel_id: channel.prefixed_id })
    end
  end
end
