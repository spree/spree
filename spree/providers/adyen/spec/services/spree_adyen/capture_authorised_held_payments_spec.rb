require 'spec_helper'

RSpec.describe SpreeAdyen::CaptureAuthorisedHeldPayments do
  use_record_fixtures

  subject(:call) { described_class.new.call(workflow) }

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
  let(:order) { spree_orders(:placed) }
  let(:payment_session) do
    Spree::PaymentSessions::Adyen.create!(
      order: order,
      payment_method: gateway,
      amount: order.total,
      currency: order.currency,
      external_id: 'CS0000000000SESSION',
      external_data: { 'session_data' => 'Ab02b4c0!SESSIONDATA', 'manual_capture' => false, 'payable' => false }
    )
  end
  let(:capture_due) { { Spree::PaymentSessions::Adyen::CAPTURE_DUE => true } }
  let!(:payment) do
    Spree::Payment.create!(
      order: order,
      payment_method: gateway,
      response_code: payment_session.external_id,
      amount: order.total,
      status: 'pending',
      source: nil,
      skip_source_requirement: true,
      metadata: { 'adyen_psp_reference' => 'PSP0000000000001', 'adyen_variant' => 'klarna' }.merge(capture_due)
    )
  end
  # The workflow defines its argument readers when it runs, so a verifying double cannot stand in.
  let(:workflow) { double('Spree::Payments::HandleWebhook', payment_session: payment_session) }
  let(:subscriber) { instance_double(SpreeAdyen::CaptureHeldPaymentsSubscriber, capture: nil) }

  before { allow(SpreeAdyen::CaptureHeldPaymentsSubscriber).to receive(:new).and_return(subscriber) }

  it 'is registered after every webhook settles a session' do
    expect(Spree.hooks.for('payments.handle_webhook.after_handle')).to include(an_instance_of(described_class))
  end

  it "captures the placed order's held payments once, clearing the due capture" do
    call

    expect(subscriber).to have_received(:capture).with(order)
    expect(payment.reload.metadata).not_to have_key(Spree::PaymentSessions::Adyen::CAPTURE_DUE)
    expect(payment.metadata['adyen_psp_reference']).to eq('PSP0000000000001')
  end

  it 'still captures on a retried job, since the due capture outlives the delivery that marked it' do
    described_class.new.call(double('Spree::Payments::HandleWebhook', payment_session: Spree::PaymentSession.find(payment_session.id)))

    expect(subscriber).to have_received(:capture).with(order)
  end

  context 'without a due capture' do
    let(:capture_due) { {} }

    it 'leaves the payment to the order.placed capture' do
      call

      expect(subscriber).not_to have_received(:capture)
    end
  end

  it 'leaves an order not placed yet to its order.placed event' do
    order.update_columns(completed_at: nil)

    call

    expect(subscriber).not_to have_received(:capture)
  end

  it "leaves another gateway's session alone" do
    bogus_session = Spree::PaymentSessions::Bogus.create!(
      order: order,
      payment_method: spree_payment_methods(:credit_card),
      amount: order.total,
      currency: order.currency,
      external_id: 'bogus_1'
    )
    allow(workflow).to receive(:payment_session).and_return(bogus_session)

    call

    expect(subscriber).not_to have_received(:capture)
  end
end
