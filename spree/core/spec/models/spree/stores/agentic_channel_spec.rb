require 'spec_helper'

RSpec.describe Spree::Store, 'Agentic channel' do
  let(:store) { @default_store }
  let!(:channel) { create(:channel, store: store, code: 'agentic', name: 'Agentic') }

  describe '#agentic_channel' do
    it 'returns the active Agentic channel' do
      expect(store.agentic_channel).to eq(channel)
    end

    it 'returns nothing when the channel is not active' do
      channel.update!(active: false)

      expect(store.agentic_channel).to be_nil
    end
  end

  describe '#agentic_api_key' do
    def key(**attributes)
      create(:api_key, store: store, key_type: 'publishable', channel: channel, server_side: false, **attributes)
    end

    it 'returns the newest active publishable key bound to the channel that is not server-side' do
      key(name: 'Older', created_at: 2.days.ago)
      newest = key(name: 'Newest', created_at: 1.day.ago)
      key(name: 'Revoked', revoked_at: Time.current)
      key(name: 'Server-side', server_side: true)
      create(:api_key, store: store, key_type: 'publishable', name: 'Unbound', server_side: false)

      expect(store.agentic_api_key).to eq(newest)
    end

    it 'never returns a key bound to no channel' do
      create(:api_key, store: store, key_type: 'publishable', name: 'Unbound', server_side: false)

      expect(store.agentic_api_key).to be_nil
    end

    it 'returns nothing when the channel is not active' do
      key(name: 'Agentic')
      channel.update!(active: false)

      expect(store.agentic_api_key).to be_nil
    end
  end
end
