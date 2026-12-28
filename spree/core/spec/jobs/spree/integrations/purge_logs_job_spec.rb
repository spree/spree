require 'spec_helper'

RSpec.describe Spree::Integrations::PurgeLogsJob do
  use_record_fixtures

  let(:integration) { Spree::Integration.create!(type: 'Spree::Integration', active: true) }
  let(:other_integration) { Spree::Integration.create!(type: 'Spree::Integration', active: true, store: spree_stores(:other)) }

  it 'deletes logs past the retention period and keeps the rest' do
    stale = Spree::IntegrationLog.create!(operation: 'create_transaction', integration: integration, created_at: 31.days.ago)
    fresh = Spree::IntegrationLog.create!(operation: 'create_transaction', integration: integration, created_at: 29.days.ago)

    described_class.perform_now

    expect(Spree::IntegrationLog.where(id: [stale.id, fresh.id])).to contain_exactly(fresh)
  end

  it "purges every integration's logs" do
    Spree::IntegrationLog.create!(operation: 'create_transaction', integration: integration, created_at: 40.days.ago)
    Spree::IntegrationLog.create!(operation: 'create_transaction', integration: other_integration, created_at: 40.days.ago)

    expect { described_class.perform_now }.to change(Spree::IntegrationLog, :count).from(2).to(0)
  end

  it 'reads the retention period from configuration' do
    allow(Spree::Config).to receive(:integration_log_retention_days).and_return(60)
    log = Spree::IntegrationLog.create!(operation: 'create_transaction', integration: integration, created_at: 40.days.ago)

    described_class.perform_now

    expect(Spree::IntegrationLog.exists?(log.id)).to be(true)
  end
end
