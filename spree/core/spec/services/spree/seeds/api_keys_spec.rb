require 'spec_helper'

RSpec.describe Spree::Seeds::ApiKeys do
  use_record_fixtures

  subject { described_class.call }

  before do
    Spree::Seeds::Stores.call
    Spree::Seeds::Channels.call
  end

  let(:store) { Spree::Store.default }

  it 'creates an unbound default key without emailing admins' do
    expect { subject }.not_to have_enqueued_mail(Spree::ApiKeyMailer)

    expect(store.api_keys.active.publishable.where(channel_id: nil).sole).to have_attributes(name: 'Default', server_side: true)
  end

  it 'is idempotent' do
    described_class.call

    expect { subject }.not_to change(Spree::ApiKey, :count)
  end

  it 'seeds every store, not only the default' do
    second_store = spree_stores(:other)

    subject

    expect(second_store.api_keys.active.publishable.where(channel_id: nil)).to exist
  end
end
