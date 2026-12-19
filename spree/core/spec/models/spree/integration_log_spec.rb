require 'spec_helper'

RSpec.describe Spree::IntegrationLog, type: :model do
  let(:integration) { create(:integration) }

  it 'is read-only once written' do
    log = create(:integration_log, integration: integration)

    expect { log.update!(operation: 'other') }.to raise_error(ActiveRecord::ReadOnlyRecord)
  end

  it 'requires an operation' do
    expect(build(:integration_log, operation: nil)).not_to be_valid
  end

  it 'lists newest first' do
    older = create(:integration_log, integration: integration, created_at: 2.days.ago)
    newer = create(:integration_log, integration: integration, created_at: 1.hour.ago)

    expect(integration.logs.newest_first).to eq([newer, older])
  end

  it 'counts refused and unanswered calls as failed' do
    ok = create(:integration_log, integration: integration, status: 201)
    refused = create(:integration_log, integration: integration, status: 400)
    unanswered = create(:integration_log, integration: integration, status: nil, error: 'Faraday::TimeoutError')

    expect(described_class.failed).to contain_exactly(refused, unanswered)
    expect(described_class.failed).not_to include(ok)
  end

  it 'counts a refusal in a successful answer as failed' do
    ok = create(:integration_log, integration: integration, status: 200)
    refused = create(:integration_log, integration: integration, status: 200, error: 'Address is incomplete')

    expect(described_class.ransack(failed: 'true').result).to contain_exactly(refused)
    expect(described_class.ransack(failed: 'false').result).to contain_exactly(ok)
  end

  it 'filters either side through Ransack' do
    ok = create(:integration_log, integration: integration, status: 201)
    refused = create(:integration_log, integration: integration, status: 400)
    unanswered = create(:integration_log, integration: integration, status: nil, error: 'Faraday::TimeoutError')

    expect(described_class.ransack(failed: 'true').result).to contain_exactly(refused, unanswered)
    expect(described_class.ransack(failed: 'false').result).to contain_exactly(ok)
    expect(described_class.ransack(failed: ['true']).result).to contain_exactly(refused, unanswered)
    expect(described_class.ransack(failed: %w[true false]).result).to contain_exactly(ok, refused, unanswered)
  end
end
