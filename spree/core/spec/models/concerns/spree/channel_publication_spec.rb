require 'spec_helper'

# Through collection publications; product and category publications share the code.
RSpec.describe Spree::ChannelPublication, type: :model do
  use_record_fixtures :catalog

  let(:store) { @default_store }
  let(:collection) { Spree::Collection.create!(name: 'Collection 1', store: store) }
  let(:channel) { store.default_channel }

  def events_sent
    sent = []
    allow_any_instance_of(Spree::Collection).to receive(:publish_event) { |_collection, name, *| sent << name }
    yield
    sent
  end

  describe 'events follow whether the publication is live' do
    it 'says nothing for a publication scheduled for later, and published once its window is moved to now' do
      publication = nil
      expect(events_sent do
        publication = Spree::CollectionPublication.create!(
          collection: collection,
          channel: channel,
          published_at: 1.day.from_now
        )
      end).
        to be_empty
      expect(publication.reload.announced).to be(false)

      expect(events_sent { publication.update!(published_at: 1.minute.ago) }).to eq(['collection.published'])
      expect(publication.reload.announced).to be(true)
    end

    it 'sends unpublished when an edit closes the window, and nothing for an edit that keeps it open' do
      publication = Spree::CollectionPublication.create!(collection: collection, channel: channel)

      expect(events_sent { publication.update!(unpublished_at: 1.week.from_now) }).to be_empty
      expect(events_sent { publication.update!(unpublished_at: 1.minute.ago) }).to eq(['collection.unpublished'])
    end

    it 'sends unpublished when a live publication is removed, and nothing when a scheduled one is' do
      live = Spree::CollectionPublication.create!(collection: collection, channel: channel)
      scheduled = Spree::CollectionPublication.create!(
        collection: Spree::Collection.create!(name: 'Collection 2', store: store),
        channel: channel,
        published_at: 1.day.from_now
      )

      expect(events_sent { live.destroy! }).to eq(['collection.unpublished'])
      expect(events_sent { scheduled.destroy! }).to be_empty
    end
  end

  # Only product publications existed before 6.1, so only theirs can be unread.
  describe 'a product publication from before 6.1' do
    let(:product) { spree_products(:shirt) }
    let(:publication) { product.product_publications.first.tap { |row| row.update_columns(announced: nil) } }

    def product_events_sent
      sent = []
      allow_any_instance_of(Spree::Product).to receive(:publish_event) { |_product, name, *| sent << name }
      yield
      sent.grep(/published/)
    end

    it 'is read by the window it had before an edit' do
      publication

      expect(product_events_sent { publication.reload.update!(unpublished_at: 1.minute.ago) }).to eq(['product.unpublished'])
    end

    it 'is taken as it is by the sweep, without an event' do
      publication

      expect(product_events_sent { Spree::ProductPublication.announce_changes(expired_only: true) }).to be_empty
      expect(publication.reload.announced).to be(true)
    end
  end

  describe '.announce_changes' do
    it 'sends the event of a window the clock opened or closed, once' do
      publication = Spree::CollectionPublication.create!(
        collection: collection,
        channel: channel,
        published_at: 1.hour.from_now,
        unpublished_at: 2.hours.from_now
      )

      travel_to(90.minutes.from_now) do
        expect(events_sent { 2.times { Spree::CollectionPublication.announce_changes(expired_only: true) } }).to eq(['collection.published'])
      end
      travel_to(3.hours.from_now) do
        expect(events_sent { 2.times { Spree::CollectionPublication.announce_changes(expired_only: true) } }).to eq(['collection.unpublished'])
      end
      expect(publication.reload.announced).to be(false)
    end
  end

  it 'sends product.published and product.unpublished for a product' do
    product = spree_products(:shirt)
    pos = Spree::Channel.create!(store: store, name: 'POS', code: 'pos')
    allow(product).to receive(:publish_event)

    publication = product.product_publications.create!(channel: pos)
    publication.destroy!

    expect(product).to have_received(:publish_event).with('product.published', nil, { channel_id: pos.prefixed_id })
    expect(product).to have_received(:publish_event).with('product.unpublished', nil, { channel_id: pos.prefixed_id })
  end
end
