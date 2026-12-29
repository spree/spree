require 'spec_helper'

RSpec.describe SpreeAdyen::PspReference do
  use_record_fixtures

  let(:store) { @default_store }
  let(:gateway) do
    SpreeAdyen::Gateway.create!(
      name: 'Adyen 1',
      preferences: { api_key: ENV.fetch('ADYEN_API_KEY', 'adyen_api_key_test'),
                     merchant_account: ENV.fetch('ADYEN_MERCHANT_ACCOUNT', 'SpreeTestECOM'),
                     test_mode: true },
      store: store
    )
  end

  it 'finds a saved card charge whose reference was not saved by its response code, never a session payment' do
    charge = adyen_session_payment(gateway: gateway, psp_reference: nil)
    charge.update_columns(response_code: 'PSPCHARGE0000001', metadata: { 'adyen_charge_sent' => { 'attempt' => 0 } })

    expect(described_class.of(charge)).to eq('PSPCHARGE0000001')
    expect(described_class.find_payment(gateway.payments.pending, 'PSPCHARGE0000001')).to eq(charge)

    charge.update_columns(metadata: {})

    expect(described_class.of(charge)).to be_nil
    expect(described_class.find_payment(gateway.payments.pending, 'PSPCHARGE0000001')).to be_nil
  end

  # As 6.0 and 6.1 recorded it, before the upgrade step has run.
  context 'with a payment that keeps its reference in metadata' do
    let!(:payment) do
      adyen_session_payment(gateway: gateway, psp_reference: nil).tap do |payment|
        payment.update_columns(metadata: { 'adyen_psp_reference' => 'PSPOLD0000000001' })
      end
    end

    before { allow(Spree::Deprecation).to receive(:warn) }

    it 'reads it from there, naming the upgrade step' do
      expect(described_class.of(payment)).to eq('PSPOLD0000000001')
      expect(Spree::Deprecation).to have_received(:warn).with(/record_adyen_psp_references/)
    end

    it 'finds the payment by it, only among those given' do
      expect(described_class.find_payment(gateway.payments.pending, 'PSPOLD0000000001')).to eq(payment)
      expect(described_class.find_payment(gateway.payments.processing, 'PSPOLD0000000001')).to be_nil
    end
  end
end
