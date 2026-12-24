# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Spree::DataFeedSubscriber do
  use_record_fixtures

  include ActiveJob::TestHelper

  let(:store) { spree_stores(:other) }
  let!(:data_feed) { Spree::DataFeed::Google.create!(name: 'test', active: true, store: store) }

  it 'subscribes to every change a feed lists, synchronously' do
    expect(described_class.subscription_patterns).to include(
      'product.updated', 'product.published', 'product.unpublished', 'product.archived', 'product.deleted',
      'variant.updated', 'price.updated', 'price_list_price.updated', 'stock_movement.created', 'media.created',
      'market.created', 'market.updated', 'market.deleted', 'store.updated'
    )
    expect(described_class.subscription_options).to include(async: false)
  end

  it 'only subscribes to declared events' do
    described_class::EVENTS.each { |name| expect { Spree::Events.catalog.verify_declared!(name) }.not_to raise_error }
  end

  describe '#handle' do
    let(:event) { Spree::Event.new(name: 'product.updated', payload: {}, store_id: store.id) }

    it "marks the event's store's feeds stale and queues one regeneration" do
      freeze_time do
        expect { described_class.new.call(event) }.
          to have_enqueued_job(Spree::DataFeeds::GenerateJob).with(data_feed.id, kind_of(Time)).at(10.minutes.from_now)
        expect(data_feed.reload.stale_at).to eq(Time.current)
      end
    end

    it 'adds nothing for more changes in the same window' do
      described_class.new.call(event)

      expect { described_class.new.call(event) }.not_to have_enqueued_job(Spree::DataFeeds::GenerateJob)
    end
  end

  describe 'published events', events: true do
    before { clear_enqueued_jobs }

    it 'marks feeds stale when a product changes' do
      product = spree_products(:elsewhere)
      data_feed.update_columns(stale_at: nil)

      product.update!(name: 'Renamed')

      expect(data_feed.reload.stale_at).to be_present
    end

    it "marks feeds stale when a market's languages change" do
      store.default_market.update!(supported_locales: %w[en de])

      expect(data_feed.reload.stale_at).to be_present
    end

    it 'marks feeds stale when another channel becomes the default' do
      Spree::Channel.create!(name: 'Channel 1', code: 'channel-1', store: store).update!(default: true)

      expect(data_feed.reload.stale_at).to be_present
    end

    it 'marks feeds stale when a channel is created as the default' do
      Spree::Channel.create!(name: 'Channel 2', code: 'channel-2', store: store, default: true)

      expect(data_feed.reload.stale_at).to be_present
    end

    it 'marks feeds stale when a product joins or leaves a catalog' do
      catalog = Spree::Catalog.create!(name: 'Wholesale Catalog 1', active: true, store: store)
      product = spree_products(:elsewhere)
      data_feed.update_columns(stale_at: nil)

      catalog.add_products([product.id])
      expect(data_feed.reload.stale_at).to be_present

      data_feed.update_columns(stale_at: nil)
      catalog.remove_products([product.id])
      expect(data_feed.reload.stale_at).to be_present
    end

    it 'marks feeds stale when a seller is suspended' do
      seller = Spree::Seller.create!(name: 'Seller 1', status: 'approved', terms_accepted_at: Time.current, store: store)
      data_feed.update_columns(stale_at: nil)

      seller.update!(status: 'suspended')

      expect(data_feed.reload.stale_at).to be_present
    end

    it "marks feeds stale when a product's custom field is saved on its own" do
      product = spree_products(:elsewhere)
      definition = Spree::CustomFieldDefinition.create!(
        namespace: 'custom',
        key: 'custom_field_1',
        label: 'Custom Field',
        field_type: 'Spree::CustomFields::ShortText',
        storefront_visible: true,
        store: store,
        resource_type: 'Spree::Product'
      )
      data_feed.update_columns(stale_at: nil)

      product.custom_fields.create!(custom_field_definition: definition, value: 'Acme')

      expect(data_feed.reload.stale_at).to be_present
    end

    it 'marks feeds stale when the storefront URL setting changes' do
      store.update!(preferred_storefront_url: 'https://shop.example.com')

      expect(data_feed.reload.stale_at).to be_present
    end
  end
end
