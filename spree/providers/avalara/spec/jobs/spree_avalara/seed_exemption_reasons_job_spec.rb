require 'spec_helper'

RSpec.describe SpreeAvalara::SeedExemptionReasonsJob do
  let(:store) { @default_store }

  it 'gives the store a reason per entity use code' do
    described_class.perform_now(store.id)

    expect(store.tax_exemption_reasons.pluck(:code)).to include('A', 'G', 'M', 'N', 'W')
  end

  it 'skips a store that no longer exists' do
    expect { described_class.perform_now(0) }.not_to raise_error
  end

  it 'retries when seeding fails' do
    allow(SpreeAvalara::SeedExemptionReasons).to receive(:call).and_raise(ActiveRecord::RecordNotUnique)

    expect { described_class.perform_now(store.id) }.to have_enqueued_job(described_class).with(store.id)
  end
end
