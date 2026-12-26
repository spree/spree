require 'spec_helper'

RSpec.describe Spree::Oauth::PurgeUnusedClientsJob, type: :job do
  use_record_fixtures

  let(:owner) { { resource_owner_id: spree_customers(:jane).id, resource_owner_type: 'Spree::Customer' } }

  def client(name, created_at: 2.days.ago, from_document: true)
    Spree::OauthApplication.create!(
      store: (@default_store unless from_document), name: name, uid: "https://#{name}.example/client.json", redirect_uri: 'https://example.test/cb',
      confidential: false, created_at: created_at, client_id_metadata_materialized_at: (created_at if from_document)
    )
  end

  it 'deletes only clients read from a document that nobody approved within a day' do
    unused = client('unused')
    kept = [client('recent', created_at: 23.hours.ago), client('registered', from_document: false), client('granted'), client('connected')]
    kept[2].access_grants.create!(**owner, redirect_uri: 'https://example.test/cb', expires_in: 600, revoked_at: Time.current)
    kept[3].access_tokens.create!(**owner, expires_in: 7200, revoked_at: Time.current)
    # A token without a client must not hide the others.
    Spree::OauthAccessToken.create!(**owner, expires_in: 7200)

    described_class.perform_now

    expect(Spree::OauthApplication.where(id: [unused, *kept])).to match_array(kept)
  end

  it 'is scheduled daily' do
    entry = Spree::RecurringJobs.list.find { |job| job[:class] == described_class.name }

    expect(entry).to include(cron: '30 4 * * *')
  end
end
