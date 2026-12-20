require 'spec_helper'

RSpec.describe Spree::Store, 'Agentic channel' do
  let(:store) { @default_store }
  let(:channel) { store.agentic_channel }

  describe '#ensure_agentic_channel' do
    it 'gives a new store an Agentic channel' do
      expect(create(:store).agentic_channel).to have_attributes(name: 'Agentic', code: 'agentic', active: true, default: false)
    end

    it 'gives the channel a publishable key that is not server-side' do
      new_store = create(:store)

      expect(new_store.agentic_api_key).to have_attributes(name: 'Agentic', server_side: false, channel: new_store.agentic_channel)
    end

    it "copies the default channel's publications in the background" do
      expect { create(:store) }.to have_enqueued_job(Spree::Channels::CopyPublicationsJob)
    end

    it 'does nothing when the store has one' do
      expect { store.ensure_agentic_channel }.not_to change(Spree::Channel, :count)
    end
  end

  describe '#agentic_channel' do
    it 'keeps the channel when its name and code change' do
      channel.update!(name: 'AI agents', code: 'ai-agents')

      expect(store.reload.agentic_channel).to eq(channel)
    end

    it 'is cleared when the channel is deleted' do
      channel.api_keys.each(&:revoke!)
      channel.destroy!

      expect(store.reload.agentic_channel_id).to be_nil
    end
  end

  describe '#agentic_api_key' do
    before { channel.api_keys.delete_all }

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
  end
end
