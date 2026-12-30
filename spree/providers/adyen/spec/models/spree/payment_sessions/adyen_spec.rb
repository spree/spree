require 'spec_helper'

RSpec.describe Spree::PaymentSessions::Adyen do
  use_record_fixtures

  let(:gateway) do
    SpreeAdyen::Gateway.create!(
      name: 'Adyen 1',
      preferences: { api_key: ENV.fetch('ADYEN_API_KEY', 'adyen_api_key_test'),
                     merchant_account: ENV.fetch('ADYEN_MERCHANT_ACCOUNT', 'SpreeTestECOM'),
                     test_mode: true },
      preferred_client_key: 'test_CLIENTKEY',
      preferred_hmac_key: '44782DEF547AAA06C910C43932B1EB0C71FC68D9D0C057550C48EC2ACF6BA056',
      preferred_webhook_id: 'WBHK00000000000000000000'
    )
  end
  let(:order) { spree_orders(:draft) }
  let(:session) do
    Spree::PaymentSessions::Adyen.create!(
      order: order,
      payment_method: gateway,
      amount: order.total,
      currency: order.currency,
      external_id: 'CS0000000000SESSION',
      external_data: { 'session_data' => 'Ab02b4c0!SESSIONDATA', 'manual_capture' => false, 'payable' => false }
    )
  end
  let(:result) do
    SpreeAdyen::Result.new(psp_reference: 'PSP0000000000009', result_code: 'Authorised', variant: 'klarna_paynow',
                           amount: session.amount, currency: session.currency, payments_count: 1)
  end

  it 'attaches no source before settlement' do
    expect(session.payment_source_for_settlement).to be_nil
  end

  it 'records the PSP reference and the variant, never the raw report' do
    payment = session.settle_payment!(captured: false, metadata: result.to_h)

    expect(payment.reload.external_id_for('adyen')).to eq('PSP0000000000009')
    expect(payment.metadata).to eq('adyen_variant' => 'klarna_paynow',
                                   Spree::Payment::PROVIDER_REFERENCE => 'PSP0000000000009')
  end

  it 'records the card checks Adyen reported' do
    result.assign_attributes(variant: 'visa', avs_result: '15 Postal code matches, address not checked', cvc_result: '1 Matches')

    payment = session.settle_payment!(captured: false, metadata: result.to_h)

    expect(payment.reload).to have_attributes(avs_response: 'P', cvv_response_code: 'M', cvv_response_message: 'Matches')
  end

  it 'records the card checks of an authorisation that arrives after the payment was created without them' do
    payment = session.settle_payment!(captured: false, metadata: result.to_h)
    result.assign_attributes(avs_result: '2 Neither postal code nor address match', cvc_result: '1 Matches')

    expect(session.settle_payment!(captured: false, metadata: result.to_h)).to eq(payment)
    expect(payment.reload).to have_attributes(avs_response: 'N', cvv_response_code: 'M')
  end

  it 'fills in the check a payment is missing without replacing the one it has' do
    result.assign_attributes(variant: 'visa', cvc_result: '1 Matches')
    payment = session.settle_payment!(captured: false, metadata: result.to_h)
    result.assign_attributes(avs_result: '7 Both postal code and address match', cvc_result: '2 Doesn\'t match')

    session.settle_payment!(captured: false, metadata: result.to_h)

    expect(payment.reload).to have_attributes(avs_response: 'Y', cvv_response_code: 'M', cvv_response_message: 'Matches')
  end

  it 'never takes card checks from another PSP reference' do
    payment = session.settle_payment!(captured: false, metadata: result.to_h)
    result.assign_attributes(psp_reference: 'PSPOTHER00000001', avs_result: '2 Neither postal code nor address match')

    session.settle_payment!(captured: false, metadata: result.to_h)

    expect(payment.reload.avs_response).to be_nil
  end

  it 'records no card checks when Adyen reported none' do
    payment = session.settle_payment!(captured: false, metadata: result.to_h)

    expect(payment.reload).to have_attributes(avs_response: nil, cvv_response_code: nil)
  end

  context 'with a payment Adyen has only received' do
    let(:received) do
      SpreeAdyen::Result.new(psp_reference: 'PSP0000000000009', result_code: 'Received', session_status: 'paymentPending',
                             payments_count: 1)
    end

    it 'marks it as awaiting authorisation' do
      payment = session.settle_payment!(captured: false, metadata: received.to_h)

      expect(payment.metadata).to include(described_class::AWAITING_AUTHORISATION => true)
    end

    it 'takes a refusal under its PSP reference as its own, and no other' do
      payment = session.settle_payment!(captured: false, metadata: received.to_h)

      expect(session.refused_payment?(payment, 'reference' => 'PSP0000000000009')).to be(true)
      expect(session.refused_payment?(payment, 'reference' => 'PSPOTHER00000001')).to be(false)
    end

    it 'clears the mark when the authorisation settles the same payment, naming the method the pending result left out' do
      payment = session.settle_payment!(captured: false, metadata: received.to_h)
      expect(payment.metadata['adyen_variant']).to be_nil

      expect(session.settle_payment!(captured: false, metadata: result.to_h)).to eq(payment)
      expect(payment.reload.metadata).not_to have_key(described_class::AWAITING_AUTHORISATION)
      expect(payment.metadata['adyen_variant']).to eq('klarna_paynow')
    end

    it 'records the card checks the authorisation reports' do
      payment = session.settle_payment!(captured: false, metadata: received.to_h)
      result.assign_attributes(avs_result: '2 Neither postal code nor address match', cvc_result: '2 Doesn\'t match')

      session.settle_payment!(captured: false, metadata: result.to_h)

      expect(payment.reload).to have_attributes(avs_response: 'N', cvv_response_code: 'N')
    end

    it 'leaves the capture to order.placed when the order is not placed yet' do
      session.settle_payment!(captured: false, metadata: received.to_h)

      expect(session.settle_payment!(captured: false, metadata: result.to_h).metadata).not_to have_key(described_class::CAPTURE_DUE)
    end

    it 'marks the capture due when the order was placed before the authorisation' do
      session.settle_payment!(captured: false, metadata: received.to_h)
      session.owner.update_columns(completed_at: Time.current)

      expect(session.settle_payment!(captured: false, metadata: result.to_h).metadata).to include(described_class::CAPTURE_DUE => true)
    end
  end

  describe '#refused_attempt_reference' do
    it 'names a refusal under any other PSP reference as an attempt at checkout' do
      session.settle_payment!(captured: false, metadata: result.to_h)

      expect(session.refused_attempt_reference('reference' => 'PSPREFUSED000001')).to eq('PSPREFUSED000001')
      expect(session.refused_attempt_reference('reference' => result.psp_reference)).to be_nil
    end

    it 'names a refusal before any payment as an attempt at checkout' do
      expect(session.refused_attempt_reference('reference' => 'PSPREFUSED000001')).to eq('PSPREFUSED000001')
      expect(session.refused_attempt_reference({})).to be_nil
    end
  end

  it 'takes no refusal as that of a payment Adyen authorised' do
    payment = session.settle_payment!(captured: false, metadata: result.to_h)

    expect(session.refused_payment?(payment, 'reference' => 'PSP0000000000009')).to be(false)
  end

  it "stores another method under the variant's 5.x class" do
    payment = session.settle_payment!(captured: false, metadata: result.to_h)

    expect(payment.source).to be_a(SpreeAdyen::PaymentSources::Klarna)
    expect(payment.source.adyen_variant).to eq('klarna_paynow')
  end

  it 'names the PSP reference as the capture reference' do
    payment = session.settle_payment!(captured: true, metadata: result.to_h)

    expect(session.capture_reference_for_settlement(payment)).to eq('PSP0000000000009')
    expect(payment.capture_events.sole.transaction_id).to eq('PSP0000000000009')
  end

  it 'reads whether it is payable and what it asked Adyen' do
    session.update!(external_data: { 'payable' => true, 'manual_capture' => true })

    expect(session).to be_payable
    expect(session).to be_manual_capture
  end
end
