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
end
