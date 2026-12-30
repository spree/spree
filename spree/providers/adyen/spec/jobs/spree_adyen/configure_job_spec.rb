require 'spec_helper'

RSpec.describe SpreeAdyen::ConfigureJob, type: :job do
  let(:gateway) do
    SpreeAdyen::Gateway.create!(
      name: 'Adyen 1',
      preferences: { api_key: ENV.fetch('ADYEN_API_KEY', 'adyen_api_key_test'),
                     merchant_account: ENV.fetch('ADYEN_MERCHANT_ACCOUNT', 'SpreeTestECOM'),
                     test_mode: true }
    )
  end

  it 'configures the payment method' do
    expect(SpreeAdyen::Configure).to receive(:call).with(gateway)

    described_class.perform_now(gateway.id)
  end

  it 'skips a payment method that is not Adyen' do
    expect(SpreeAdyen::Configure).not_to receive(:call)

    described_class.perform_now(Spree::Gateway::Bogus.create!(name: 'Credit Card 1').id)
  end

  # PayPal's webhook job runs on Spree's default queue, through its own
  # overridable queue setting; this job does the same.
  it "runs on the gem's queue, Spree's default unless set" do
    expect(SpreeAdyen.queue).to eq(Spree.queues.default)

    SpreeAdyen.queue = :adyen
    expect(described_class.new.queue_name).to eq('adyen')
  ensure
    SpreeAdyen.queue = nil
  end
end
