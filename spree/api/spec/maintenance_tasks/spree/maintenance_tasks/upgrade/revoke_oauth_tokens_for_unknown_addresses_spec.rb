require 'spec_helper'

RSpec.describe Spree::MaintenanceTasks::Upgrade::RevokeOauthTokensForUnknownAddresses do
  use_record_fixtures

  let(:application) do
    @default_store.oauth_applications.create!(name: 'Claude', redirect_uri: 'https://example.test/cb', confidential: false)
  end
  let!(:known) { token_for(Spree::Api::Oauth.resource_identifier(:admin)) }
  let!(:foreign) { token_for('https://old.example.com/api/v3/admin') }

  def token_for(resource)
    application.access_tokens.create!(resource_owner: spree_admin_users(:admin), scopes: 'read_products', expires_in: 7200, resource: resource)
  end

  def run_task(dry_run: false)
    result = Spree::MaintenanceTasks::Start.call(task_name: described_class.name, initiated_via: 'cli', dry_run: dry_run)
    Spree::MaintenanceTasks::RunJob.perform_now(result.value.id)
    result.value.reload
  end

  it 'revokes tokens issued for an address that is not listed, and no other' do
    expect(run_task.tallies).to include('revoked' => 1, 'kept' => 1)

    expect(foreign.reload).to be_revoked
    expect(known.reload).not_to be_revoked
  end

  it 'changes nothing in a dry run' do
    expect(run_task(dry_run: true).tallies).to include('would_revoke' => 1)

    expect(foreign.reload).not_to be_revoked
  end

  it 'changes nothing while the main address is not set, even with others listed' do
    allow(Spree::Api::Oauth).to receive_messages(application_origin: '', additional_origins: ['https://admin.example.com'])
    run_task

    expect(foreign.reload).not_to be_revoked
  end
end
