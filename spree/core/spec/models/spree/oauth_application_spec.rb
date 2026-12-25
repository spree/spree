require 'spec_helper'

RSpec.describe Spree::OauthApplication do
  use_record_fixtures

  let(:attributes) { { name: 'Agent', redirect_uri: 'https://example.test/cb', confidential: false } }

  it 'belongs to the current store when a merchant registers it' do
    expect(described_class.create!(attributes).store).to eq(@default_store)
  end

  it 'cannot be registered without a store' do
    allow(Spree::Current).to receive(:store).and_return(nil)

    expect(described_class.new(attributes)).not_to be_valid
  end

  it 'belongs to no store when read from its metadata document' do
    client = described_class.create!(**attributes, uid: 'https://agent.example/client.json', client_id_metadata_materialized_at: Time.current)

    expect(client.store_id).to be_nil
    expect(described_class.for_store(@default_store)).to include(client)
  end
end
