require 'spec_helper'

RSpec.describe Spree::Channel, type: :model do
  use_record_fixtures

  let(:store) { @default_store }

  describe 'validations' do
    it 'derives code from name when blank' do
      channel = described_class.new(store: store, name: 'Point of Sale')
      channel.valid?
      expect(channel.code).to eq('point-of-sale')
    end

    it 'normalizes an explicit code' do
      channel = described_class.new(store: store, name: 'POS', code: 'My Channel!')
      channel.valid?
      expect(channel.code).to eq('my-channel')
    end

    it 'normalizes ASCII-8BIT codes without raising' do
      ascii8 = String.new('pos').force_encoding(Encoding::ASCII_8BIT)
      expect { described_class.find_by(code: ascii8) }.not_to raise_error
    end

    it 'requires code unique within a store only' do
      described_class.create!(store: store, name: 'POS', code: 'pos')
      duplicate = described_class.new(store: store, name: 'POS 2', code: 'pos')

      expect(duplicate).not_to be_valid
      expect(duplicate.errors[:code]).to be_present
      # Auto-seeded 'online' channel is fine; we test the same arbitrary code.
      expect(described_class.new(store: spree_stores(:other), name: 'POS', code: 'pos')).to be_valid
    end
  end

  describe '.active scope' do
    it 'filters active channels only' do
      fresh_store = spree_stores(:other).tap { |s| s.channels.delete_all }
      active = described_class.create!(store: fresh_store, name: 'A', code: 'a', active: true)
      described_class.create!(store: fresh_store, name: 'B', code: 'b', active: false)

      expect(fresh_store.channels.active).to contain_exactly(active)
    end
  end

  describe 'preferences' do
    around do |example|
      registered = Spree.order_routing.strategies.dup
      example.run
      Spree.order_routing.strategies.replace(registered)
    end

    it 'falls back to nil order_routing_strategy by default' do
      channel = described_class.new(store: store, name: 'POS', code: 'pos')
      expect(channel.preferred_order_routing_strategy).to be_nil
    end

    it 'persists a registered custom routing strategy override' do
      stub_const('CustomStrategy', Class.new(Spree::OrderRouting::Strategy::Base))
      Spree.order_routing.strategies << CustomStrategy
      channel = described_class.create!(
        store: store, name: 'POS', code: 'pos',
        preferred_order_routing_strategy: 'CustomStrategy'
      )
      expect(channel.reload.preferred_order_routing_strategy).to eq('CustomStrategy')
    end

    it 'stores the class name of a strategy named by its shorthand' do
      channel = described_class.new(store: store, name: 'POS', code: 'pos', preferred_order_routing_strategy: 'rules')

      expect(channel.preferred_order_routing_strategy).to eq('Spree::OrderRouting::Strategy::Rules')
      expect(channel).to be_valid
    end

    it 'rejects an unregistered routing strategy override' do
      channel = described_class.new(
        store: store, name: 'POS', code: 'pos',
        preferred_order_routing_strategy: 'Spree::OrderRouting::Strategy::Reducer'
      )
      expect(channel).not_to be_valid
      expect(channel.errors[:preferred_order_routing_strategy]).to be_present
    end
  end

  describe '#can_be_deleted?' do
    let(:fresh_store) { spree_stores(:other).tap { |s| s.channels.delete_all } }
    let!(:default_channel) { described_class.create!(store: fresh_store, name: 'Default', code: 'online', default: true) }
    let!(:secondary) { described_class.create!(store: fresh_store, name: 'POS', code: 'pos') }

    it 'is true for non-default channels' do
      expect(secondary.can_be_deleted?).to be true
    end

    it 'is false for the default channel' do
      expect(default_channel.can_be_deleted?).to be false
    end

    it 'blocks +destroy+ on the default channel and surfaces an error' do
      expect(default_channel.destroy).to be false
      expect(default_channel.errors[:base]).to include(/cannot be deleted/i)
      expect(described_class.find_by(id: default_channel.id)).to eq(default_channel)
    end

    it 'allows destroying non-default channels' do
      expect { secondary.destroy! }.to change(described_class, :count).by(-1)
    end

    context 'with bound API keys' do
      let!(:bound_key) do
        Spree::ApiKey.create!(
          name: 'API key 1',
          server_side: false,
          key_type: 'publishable',
          store: fresh_store,
          channel: secondary
        )
      end

      it 'is false while an active key is bound' do
        expect(secondary.can_be_deleted?).to be false
      end

      it 'blocks +destroy+ and keeps the binding intact' do
        expect(secondary.destroy).to be false
        expect(secondary.errors[:base]).to include(/active API keys/i)
        expect(bound_key.reload.channel_id).to eq(secondary.id)
      end

      it 'allows destroy once the key is revoked, nullifying the historical binding' do
        bound_key.revoke!

        expect { secondary.destroy! }.to change(described_class, :count).by(-1)
        expect(bound_key.reload.channel_id).to be_nil
      end
    end
  end

  describe '#ensure_publishable_api_key' do
    let(:channel) { Spree::Channel.create!(code: 'channel-1', store: store, name: 'Point of Sale') }

    it 'creates a server-side publishable key bound to the channel, named after it' do
      expect(channel.ensure_publishable_api_key).to have_attributes(
        name: 'Point of Sale', key_type: 'publishable', server_side: true, channel: channel, store: store
      )
    end

    it 'returns the existing key' do
      key = channel.ensure_publishable_api_key

      expect(channel.ensure_publishable_api_key).to eq(key)
    end

    it 'keeps server-side and browser keys apart' do
      expect(channel.ensure_publishable_api_key(server_side: false)).not_to eq(channel.ensure_publishable_api_key)
    end

    it "numbers the name when one of the store's keys has it" do
      Spree::ApiKey.create!(server_side: false, key_type: 'publishable', store: store, name: 'point of sale')

      expect(channel.ensure_publishable_api_key.name).to eq('Point of Sale 2')
    end

    it 'is called on create only when asked' do
      expect(Spree::Channel.create!(name: 'Channel 2', code: 'channel-2', store: store).api_keys).to be_empty
      expect(Spree::Channel.create!(
        name: 'Channel 3',
        code: 'channel-3',
        store: store,
        create_publishable_api_key: true
      ).api_keys.count).to eq(1)
    end
  end

  describe '#ensure_default_order_routing_rules' do
    it 'creates the three built-in rules in priority order on create' do
      expect { described_class.create!(store: store, name: 'POS', code: 'pos') }.
        to change(Spree::OrderRoutingRule, :count).by(3)

      rules = described_class.find_by(code: 'pos').order_routing_rules.ordered
      expect(rules.map(&:class)).to eq([
        Spree::OrderRouting::Rules::PreferredLocation,
        Spree::OrderRouting::Rules::MinimizeSplits,
        Spree::OrderRouting::Rules::DefaultLocation
      ])
      expect(rules.map(&:position)).to eq([1, 2, 3])
    end

    it 'is idempotent — re-invoking does not create duplicates' do
      channel = described_class.create!(store: store, name: 'POS', code: 'pos')
      expect { channel.send(:ensure_default_order_routing_rules) }.
        not_to change(Spree::OrderRoutingRule, :count)
    end
  end

  describe '#add_products' do
    let(:channel) { described_class.create!(store: store, name: 'POS', code: 'pos') }
    let(:product) { spree_products(:shirt) }
    let(:other_product) { spree_products(:cap) }

    before { Spree::ProductPublication.where(channel: channel).delete_all }

    it 'publishes the listed products' do
      expect { channel.add_products([product.id, other_product.id]) }.
        to change { Spree::ProductPublication.where(channel: channel).count }.by(2)
    end

    it 'is idempotent — upserts on the [channel_id, product_id, store_id] unique index' do
      channel.add_products([product.id])

      expect { channel.add_products([product.id]) }.
        not_to change { Spree::ProductPublication.where(channel: channel, product: product).count }
    end

    it 'updates the publication window on re-publish' do
      channel.add_products([product.id])

      future = 1.day.from_now.change(usec: 0)
      channel.add_products([product.id], published_at: future)

      publication = Spree::ProductPublication.find_by(channel: channel, product: product)
      expect(publication.published_at).to be_within(1.second).of(future)
    end

    it 'preserves existing publication windows when re-published without dates' do
      future_start = 1.day.from_now.change(usec: 0)
      future_end = 1.week.from_now.change(usec: 0)
      channel.add_products([product.id], published_at: future_start, unpublished_at: future_end)

      # Re-publish without window kwargs — the existing schedule must survive.
      channel.add_products([product.id])

      publication = Spree::ProductPublication.find_by(channel: channel, product: product)
      expect(publication.published_at).to be_within(1.second).of(future_start)
      expect(publication.unpublished_at).to be_within(1.second).of(future_end)
    end

    it 'is a no-op when product_ids is empty' do
      expect(channel.add_products([])).to eq(0)
    end

    it 'touches the channel' do
      channel.update_column(:updated_at, 1.day.ago)
      old_updated_at = channel.reload.updated_at

      travel(1.second) do
        channel.add_products([product.id])
      end

      expect(channel.reload.updated_at).to be > old_updated_at
    end
  end

  shared_examples 'publishes records on channels' do |record_class, event_prefix|
    let(:channel) { described_class.create!(store: store, name: 'POS', code: 'pos') }
    let(:record) { record_class.create!(name: 'Summer', store: store) }
    let(:model_class) { record.class }

    describe '#publish_records' do
      it 'publishes the records, idempotently' do
        channel.publish_records(model_class, [record.id])

        expect { channel.publish_records(model_class, [record.id]) }.not_to change { record.publications.count }
        expect(record.publications.published.exists?(channel: channel)).to be(true)
      end

      it 'keeps an existing window when re-published without one' do
        future = 1.day.from_now.change(usec: 0)
        channel.publish_records(model_class, [record.id], published_at: future)
        channel.publish_records(model_class, [record.id])

        expect(record.reload.publication_for(channel).published_at).to eq(future)
      end

      context 'events', events: true do
        before { Spree::Events.reset! }
        after { Spree::Events.reset! }

        # A bulk publish announces its rows in a job.
        around { |example| perform_enqueued_jobs(only: Spree::Publications::AnnounceJob) { example.run } }

        attr_reader :published

        def published_events(name)
          @published = []
          Spree::Events.subscribe(name, async: false) { |event| published << event }
          Spree::Events.activate!
          yield
          published
        end

        it 'announces each new publication once' do
          events = published_events("#{event_prefix}.published") do
            channel.publish_records(model_class, [record.id])
            channel.publish_records(model_class, [record.id])
          end

          expect(events.size).to eq(1)
          expect(events.first.payload['id']).to eq(record.prefixed_id)
          expect(events.first.metadata['channel_id']).to eq(channel.prefixed_id)
        end

        it 'stays silent when asked to, and leaves nothing for the sweep to announce' do
          events = published_events("#{event_prefix}.published") do
            channel.publish_records(model_class, [record.id], publish_events: false)
            record.publications.klass.announce_changes
          end

          expect(events).to be_empty
        end

        it 'announces a publication scheduled for later only when its window opens' do
          events = published_events("#{event_prefix}.published") do
            channel.publish_records(model_class, [record.id], published_at: 1.hour.from_now)
            expect(published.size).to eq(0)
            travel_to(2.hours.from_now) { record.publications.klass.announce_changes(expired_only: true) }
          end

          expect(events.size).to eq(1)
        end

        it 'announces each removed publication' do
          channel.publish_records(model_class, [record.id])

          expect(published_events("#{event_prefix}.unpublished") { channel.unpublish_records(model_class, [record.id]) }.size).to eq(1)
        end
      end
    end

    describe '#unpublish_records' do
      it 'unpublishes the records' do
        channel.publish_records(model_class, [record.id])

        expect(channel.unpublish_records(model_class, [record.id])).to eq(1)
        expect(record.publications.exists?(channel: channel)).to be(false)
      end
    end

    describe '.publish_records' do
      it 'publishes on every channel in scope' do
        channel
        store.channels.publish_records(model_class, record.id)

        expect(record.reload.channels).to match_array(store.channels)
      end
    end
  end

  it_behaves_like 'publishes records on channels', Spree::Collection, 'collection'
  it_behaves_like 'publishes records on channels', Spree::Category, 'category'

  describe '#remove_products' do
    let(:channel) { described_class.create!(store: store, name: 'POS', code: 'pos') }
    let(:product) { spree_products(:shirt) }

    before { channel.add_products([product.id]) }

    it 'unpublishes the listed products' do
      expect { channel.remove_products([product.id]) }.
        to change { Spree::ProductPublication.where(channel: channel, product: product).count }.from(1).to(0)
    end

    it 'returns the number of publications destroyed' do
      expect(channel.remove_products([product.id])).to eq(1)
    end

    it 'is a no-op when product_ids is empty' do
      expect(channel.remove_products([])).to eq(0)
    end

    it 'touches the channel when something was unpublished' do
      channel.update_column(:updated_at, 1.day.ago)
      old_updated_at = channel.reload.updated_at

      travel(1.second) do
        channel.remove_products([product.id])
      end

      expect(channel.reload.updated_at).to be > old_updated_at
    end

    it 'does not touch the channel when nothing was unpublished' do
      stray = spree_products(:cap)
      channel.update_column(:updated_at, 1.day.ago)
      old_updated_at = channel.reload.updated_at

      channel.remove_products([stray.id])

      expect(channel.reload.updated_at).to eq(old_updated_at)
    end
  end
  describe 'fulfillment-origin allowlist' do
    let(:store) { @default_store }
    let(:channel) { Spree::Channel.create!(name: 'Channel 4', code: 'channel-4', store: store) }
    let(:warehouse) do
      Spree::StockLocation.create!(
        country_code: 'US',
        state_code: 'NY',
        active: true,
        backorderable_default: true,
        propagate_all_variants: false,
        store: store,
        name: "Warehouse #{SecureRandom.hex(3)}"
      )
    end
    let(:shop) do
      Spree::StockLocation.create!(
        country_code: 'US',
        state_code: 'NY',
        active: true,
        backorderable_default: true,
        propagate_all_variants: false,
        store: store,
        name: "Shop #{SecureRandom.hex(3)}"
      )
    end

    it 'serves every location when no allowlist is set' do
      expect(channel.serves_location?(warehouse)).to be true
      expect(channel.served_stock_locations).to include(warehouse, shop)
    end

    it 'serves only allowlisted locations otherwise' do
      channel.stock_locations = [warehouse]

      expect(channel.serves_location?(warehouse)).to be true
      expect(channel.serves_location?(shop)).to be false
      expect(channel.served_stock_locations).to eq([warehouse])
    end

    it 'destroys only the join row, never the stock location itself' do
      channel.stock_locations = [warehouse, shop]

      expect { channel.stock_locations = [warehouse] }.
        to change { channel.channel_stock_locations.reload.count }.from(2).to(1)

      expect(shop.reload).to be_persisted
      expect(shop.deleted_at).to be_nil
      expect(Spree::StockLocation.where(id: [warehouse.id, shop.id]).count).to eq(2)
    end

    it 'leaves the stock locations behind when the channel is destroyed' do
      channel.stock_locations = [warehouse, shop]

      expect { channel.destroy! }.
        to change { Spree::ChannelStockLocation.where(channel_id: channel.id).count }.from(2).to(0)

      expect(Spree::StockLocation.where(id: [warehouse.id, shop.id]).count).to eq(2)
      expect([warehouse, shop].map { |location| location.reload.deleted_at }).to all(be_nil)
    end
  end
end
