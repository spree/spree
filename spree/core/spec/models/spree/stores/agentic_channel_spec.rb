require 'spec_helper'

RSpec.describe Spree::Store, 'Agentic channel' do
  let(:store) { @default_store }
  let!(:channel) { create(:channel, store: store, code: 'agentic', name: 'Agentic') }

  before { store.update!(agentic_channel: channel) }

  describe '#agentic_channel' do
    it 'returns the active Agentic channel' do
      expect(store.agentic_channel).to eq(channel)
    end

    it 'returns nothing when the channel is not active' do
      channel.update!(active: false)

      expect(store.reload.agentic_channel).to be_nil
    end

    it 'keeps the channel when its name and code change' do
      channel.update!(name: 'AI agents', code: 'ai-agents')

      expect(store.reload.agentic_channel).to eq(channel)
    end

    it 'is not a channel the store does not point at, whatever its code' do
      store.update!(agentic_channel: nil)

      expect(store.reload.agentic_channel).to be_nil
    end

    it 'is cleared when the channel is deleted' do
      channel.destroy!

      expect(store.reload.agentic_channel_id).to be_nil
    end

    it "cannot be another store's channel" do
      store.agentic_channel = create(:channel, store: create(:store))

      expect(store).not_to be_valid
      expect(store.errors).to include(:agentic_channel)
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

      expect(store.reload.agentic_api_key).to be_nil
    end
  end
end
