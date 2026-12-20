require 'spec_helper'

RSpec.describe Spree::Seeds::Channels do
  subject { described_class.call }

  before do
    Spree::Seeds::Stores.call
  end

  it 'creates a gated wholesale channel on the default store' do
    subject

    wholesale = Spree::Store.default.channels.find_by(code: 'wholesale')
    expect(wholesale).to be_present
    expect(wholesale.resolved_storefront_access).to eq('login_required')
    expect(wholesale.resolved_guest_checkout).to be false
    expect(wholesale.default).to be false
  end

  it 'creates an Agentic channel that follows the default channel' do
    subject

    agentic = Spree::Store.default.agentic_channel
    expect(agentic).to have_attributes(code: 'agentic')
    expect(agentic).to have_attributes(name: 'Agentic', active: true, default: false, preferred_follow_default_channel: true)
  end

  it "copies the default channel's publications when it adds the Agentic channel to an existing store" do
    store = Spree::Store.default
    store.ensure_default_channel
    product = create(:product, store: store)

    subject

    expect(product.reload.publication_for(store.reload.agentic_channel)).to be_present
  end

  it 'is idempotent' do
    described_class.call

    expect { subject }.not_to change { Spree::Channel.count }
  end

  it 'keeps the Agentic channel after its code is changed, instead of adding another' do
    described_class.call
    Spree::Store.default.agentic_channel.update!(code: 'ai-agents')

    expect { subject }.not_to change { Spree::Channel.count }
  end

  it 'seeds every store, not only the default' do
    second_store = create(:store)

    subject

    expect(second_store.channels.find_by(code: 'wholesale')).to be_present
  end
end
