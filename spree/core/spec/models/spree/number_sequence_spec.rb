require 'spec_helper'

RSpec.describe Spree::NumberSequence do
  use_record_fixtures

  let(:store) { @default_store }

  describe '.next_value' do
    it 'starts at the requested value' do
      value = described_class.next_value(store: store, resource_type: 'order', start_at: 1001)

      expect(value).to eq(1001)
    end

    it 'advances by one per call' do
      3.times.map { described_class.next_value(store: store, resource_type: 'order', start_at: 1) }.
        then { |values| expect(values).to eq([1, 2, 3]) }
    end

    it 'counts each resource type separately' do
      described_class.next_value(store: store, resource_type: 'order', start_at: 1)
      described_class.next_value(store: store, resource_type: 'order', start_at: 1)

      expect(described_class.next_value(store: store, resource_type: 'return', start_at: 1)).to eq(1)
    end

    it 'counts each store separately' do
      other_store = spree_stores(:other)
      described_class.next_value(store: store, resource_type: 'order', start_at: 1)

      expect(described_class.next_value(store: other_store, resource_type: 'order', start_at: 1)).to eq(1)
    end

    it 'ignores a changed starting value once the counter exists' do
      described_class.next_value(store: store, resource_type: 'order', start_at: 1)

      expect(described_class.next_value(store: store, resource_type: 'order', start_at: 500)).to eq(2)
    end

  end

  describe 'concurrency' do
    # Transactional tests pin one shared connection, and a transaction never
    # blocks on its own FOR UPDATE — threads interleave freely and the test
    # both proves nothing and flakes. Real parallel connections need the
    # transaction wrapper off, so this group removes the counters it leaves
    # behind. The store is a fixture, which the examples after this one need.
    self.use_transactional_tests = false

    let!(:concurrent_store) { spree_stores(:other) }

    after { described_class.where(store: concurrent_store).delete_all }

    it 'never hands out the same value twice' do
      values = Concurrent::Array.new

      threads = 4.times.map do
        Thread.new do
          ActiveRecord::Base.connection_pool.with_connection do
            values << described_class.next_value(store: concurrent_store, resource_type: 'order', start_at: 1)
          end
        end
      end
      threads.each(&:join)

      expect(values.sort).to eq([1, 2, 3, 4])
    end
  end
end
