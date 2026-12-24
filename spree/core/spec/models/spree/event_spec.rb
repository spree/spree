# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Spree::Event do
  use_record_fixtures

  let(:store) { @default_store }

  before do
    allow(Spree::Current).to receive(:store).and_return(store)
  end

  describe '#initialize' do
    it 'creates an event with name and payload' do
      event = described_class.new(
        name: 'order.placed',
        payload: { id: 1, number: 'R123' }
      )

      expect(event.name).to eq('order.placed')
      expect(event.payload).to eq({ 'id' => 1, 'number' => 'R123' })
    end

    it 'freezes the payload and metadata' do
      event = described_class.new(
        name: 'order.placed',
        payload: { id: 1 }
      )

      expect(event.payload).to be_frozen
      expect(event.metadata).to be_frozen
    end

    it 'sets created_at' do
      event = described_class.new(name: 'test', payload: {})
      expect(event.created_at).to be_within(1.second).of(Time.current)
    end

    it 'generates an id' do
      event = described_class.new(name: 'test', payload: {})
      expect(event.id).to be_present
      expect(event.id).to match(/\A[0-9a-f-]{36}\z/)
    end

    it 'includes spree_version in metadata' do
      event = described_class.new(name: 'test', payload: {})
      expect(event.metadata['spree_version']).to eq(Spree.version)
    end

    it 'accepts custom metadata' do
      event = described_class.new(
        name: 'test',
        payload: {},
        metadata: { custom_key: 'custom_value' }
      )

      expect(event.metadata['custom_key']).to eq('custom_value')
    end

    it 'deep stringifies payload keys' do
      event = described_class.new(
        name: 'test',
        payload: { nested: { deep_key: 'value' } }
      )

      expect(event.payload).to eq({ 'nested' => { 'deep_key' => 'value' } })
    end

    it 'sets store_id from Spree::Current.store' do
      event = described_class.new(name: 'test', payload: {})

      expect(event.store_id).to eq(store.id)
    end

    it 'accepts explicit store_id' do
      other_store = spree_stores(:other)
      event = described_class.new(name: 'test', store_id: other_store.id, payload: {})

      expect(event.store_id).to eq(other_store.id)
    end
  end

  describe 'actor metadata', events: true do
    let(:admin) { spree_admin_users(:admin) }

    it 'names the actor of the request that published it by prefixed id and kind' do
      Spree::Current.actor = admin

      event = Spree::Events.publish('order.approved', {})

      expect(event.metadata).to include('actor_id' => admin.prefixed_id, 'actor_type' => 'admin_user')
      expect(event.actor).to eq(admin)
    end

    it 'keeps that actor when rebuilt where someone else is acting' do
      Spree::Current.actor = admin
      published = Spree::Events.publish('order.approved', {})
      Spree::Current.actor = spree_admin_users(:admin)

      rebuilt = described_class.new(name: 'order.approved', metadata: published.metadata)

      expect(rebuilt.actor).to eq(admin)
    end

    it 'names no one when nobody is acting' do
      event = Spree::Events.publish('order.approved', {})

      expect(event.metadata.keys).not_to include('actor_id', 'actor_type')
      expect(event.actor).to be_nil
    end
  end

  describe '#store' do
    it 'returns the store for the store_id' do
      event = described_class.new(name: 'order.placed', store_id: store.id)

      expect(event.store).to eq(store)
    end

    it 'returns nil when store_id is blank' do
      allow(Spree::Current).to receive(:store).and_return(nil)
      event = described_class.new(name: 'order.placed', store_id: nil)

      expect(event.store).to be_nil
    end

    it 'memoizes the store lookup' do
      event = described_class.new(name: 'order.placed', store_id: store.id)

      expect(Spree::Store).to receive(:find_by).once.and_return(store)

      2.times { event.store }
    end
  end

  describe '#resource_type' do
    it 'extracts the resource type from the event name' do
      event = described_class.new(name: 'order.placed', payload: {})
      expect(event.resource_type).to eq('order')
    end

    it 'handles nested event names' do
      event = described_class.new(name: 'stock_level.low_stock', payload: {})
      expect(event.resource_type).to eq('stock_level')
    end
  end

  describe '#action' do
    it 'extracts the action from the event name' do
      event = described_class.new(name: 'order.placed', payload: {})
      expect(event.action).to eq('placed')
    end

    it 'handles multi-part actions' do
      event = described_class.new(name: 'stock_level.low_stock', payload: {})
      expect(event.action).to eq('low_stock')
    end
  end

  describe '.matches?' do
    it 'matches exact names' do
      expect(described_class.matches?('order.placed', 'order.placed')).to be true
      expect(described_class.matches?('order.placed', 'order.canceled')).to be false
    end

    it 'matches wildcard patterns' do
      expect(described_class.matches?('order.placed', 'order.*')).to be true
      expect(described_class.matches?('order.canceled', 'order.*')).to be true
      expect(described_class.matches?('product.create', 'order.*')).to be false
    end

    it 'matches global wildcard' do
      expect(described_class.matches?('order.placed', '*')).to be true
      expect(described_class.matches?('anything.here', '*')).to be true
    end

    it 'handles complex patterns' do
      expect(described_class.matches?('order.line_item.update', 'order.line_item.*')).to be true
      expect(described_class.matches?('order.line_item.update', 'order.*')).to be true
    end

    it 'matches a wildcard anywhere in the pattern' do
      expect(described_class.matches?('order.created', '*.created')).to be true
      expect(described_class.matches?('order.line_item.created', '*.created')).to be true
      expect(described_class.matches?('order.updated', '*.created')).to be false
      expect(described_class.matches?('order.line_item.created', 'order.*.created')).to be true
      expect(described_class.matches?('order.created', 'order.*.created')).to be false
    end

    it 'treats regexp syntax in a pattern as literal text' do
      expect(described_class.matches?('order.placed', 'order.(placed|canceled)')).to be false
      expect(described_class.matches?('order.placed', 'order.p.aced')).to be false
      expect(described_class.matches?('order.placed', '.*')).to be false
      expect(described_class.matches?('order.placed', 'order.placed$')).to be false
    end
  end

  describe '#attributes' do
    it 'returns a hash representation with string keys' do
      event = described_class.new(
        name: 'order.placed',
        payload: { id: 1 },
        metadata: { user_id: 5 }
      )

      hash = event.attributes

      expect(hash['name']).to eq('order.placed')
      expect(hash['store_id']).to eq(store.id)
      expect(hash['payload']).to eq({ 'id' => 1 })
      expect(hash['metadata']['user_id']).to eq(5)
      expect(hash['created_at']).to eq(event.created_at)
    end
  end

  describe '#inspect' do
    it 'returns a readable string representation' do
      event = described_class.new(name: 'order.placed', payload: {})
      expect(event.inspect).to match(/Spree::Event id="[0-9a-f-]{36}" name="order.placed" store_id=#{store.id} created_at=/)
    end
  end
end
