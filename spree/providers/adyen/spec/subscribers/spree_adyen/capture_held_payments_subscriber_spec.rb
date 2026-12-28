require 'spec_helper'

RSpec.describe SpreeAdyen::CaptureHeldPaymentsSubscriber do
  use_record_fixtures

  subject(:handle) { described_class.new.handle(event) }

  let(:store) { @default_store }
  let(:gateway) do
    SpreeAdyen::Gateway.create!(
      name: 'Adyen 1',
      preferences: { api_key: ENV.fetch('ADYEN_API_KEY', 'adyen_api_key_test'),
                     merchant_account: ENV.fetch('ADYEN_MERCHANT_ACCOUNT', 'SpreeTestECOM'),
                     test_mode: true },
      preferred_client_key: 'test_CLIENTKEY',
      preferred_hmac_key: '44782DEF547AAA06C910C43932B1EB0C71FC68D9D0C057550C48EC2ACF6BA056',
      preferred_webhook_id: 'WBHK00000000000000000000',
      store: store
    )
  end
  let(:payment) { adyen_session_payment(gateway: gateway) }
  let(:event) { instance_double(Spree::Event, payload: { 'id' => payment.order.prefixed_id }) }
  let(:capture_workflow) { class_double(Spree::Payments::Capture, call: Spree::ServiceModule::Result.new(true, nil, nil)) }

  before { allow(Spree).to receive(:payment_capture_workflow).and_return(capture_workflow) }

  def held_by_adyen(variant)
    payment.update!(metadata: payment.metadata.merge('adyen_variant' => variant))
  end

  it 'captures a payment Adyen holds for a capture request when the method captures at checkout' do
    held_by_adyen('klarna_paylater')

    handle

    expect(capture_workflow).to have_received(:call).with(payment: payment)
  end

  it 'reports a capture Adyen refused, so someone captures it again' do
    held_by_adyen('klarna')
    refused = Spree::ServiceModule::Result.new(false, payment, Spree::ServiceModule::ResultError.new('Refused'))
    allow(capture_workflow).to receive(:call).and_return(refused)
    allow(Rails.error).to receive(:report)

    handle

    expect(Rails.error).to have_received(:report).with(
      an_instance_of(Spree::Core::GatewayError).and(having_attributes(message: 'Refused')),
      handled: true, context: { payment_id: payment.prefixed_id, order_id: payment.order.prefixed_id }
    )
  end

  it 'leaves a card, which Adyen captured itself' do
    held_by_adyen('visa')

    handle

    expect(capture_workflow).not_to have_received(:call)
  end

  it 'leaves a held method when the method captures later' do
    gateway.update!(capture_method: 'manual')
    held_by_adyen('klarna')

    handle

    expect(capture_workflow).not_to have_received(:call)
  end

  it 'captures a held payment that settled authorized, though the switch for Adyen capturing it was turned on since' do
    held_by_adyen('klarna')
    gateway.update!(preferred_held_methods_auto_captured: true)

    handle

    expect(capture_workflow).to have_received(:call).with(payment: payment)
  end

  it 'leaves a payment that is no longer authorized' do
    held_by_adyen('klarna')
    payment.update_columns(status: 'requested')

    handle

    expect(capture_workflow).not_to have_received(:call)
  end

  it 'leaves a payment Adyen has only received, until its authorisation arrives' do
    held_by_adyen('klarna')
    payment.update!(metadata: payment.metadata.merge(Spree::PaymentSessions::Adyen::AWAITING_AUTHORISATION => true))

    handle

    expect(capture_workflow).not_to have_received(:call)
  end

  it 'does nothing for an order that no longer exists' do
    missing = instance_double(Spree::Event, payload: { 'id' => 'or_missing' })

    expect { described_class.new.handle(missing) }.not_to raise_error
  end
end
