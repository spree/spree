require 'spec_helper'

RSpec.describe Spree::Seeds::ApiKeys do
  subject { described_class.call }

  before do
    Spree::Seeds::Stores.call
    Spree::Seeds::Channels.call
  end

  it 'creates an unbound default key and a wholesale-bound key' do
    subject

    store = Spree::Store.default
    wholesale = store.channels.find_by(code: 'wholesale')

    expect(store.api_keys.active.publishable.where(channel_id: nil)).to exist
    expect(store.api_keys.active.publishable.where(channel: wholesale)).to exist
  end

  it 'creates server-side keys without emailing admins' do
    expect { subject }.not_to have_enqueued_mail(Spree::ApiKeyMailer)
    expect(Spree::Store.default.api_keys.publishable.where.not(name: 'Agentic')).to all(be_server_side)
  end

  it 'creates an Agentic key that is not server-side and is bound to the Agentic channel' do
    subject

    store = Spree::Store.default
    expect(store.agentic_api_key).to have_attributes(name: 'Agentic', key_type: 'publishable', server_side: false,
                                                     channel: store.agentic_channel)
  end

  it 'is idempotent' do
    described_class.call

    expect { subject }.not_to change { Spree::ApiKey.count }
  end

  it 'seeds every store, not only the default' do
    second_store = create(:store)
    Spree::Seeds::Channels.call

    subject

    wholesale = second_store.channels.find_by(code: 'wholesale')
    expect(second_store.api_keys.active.publishable.where(channel_id: nil)).to exist
    expect(second_store.api_keys.active.publishable.where(channel: wholesale)).to exist
  end
end
