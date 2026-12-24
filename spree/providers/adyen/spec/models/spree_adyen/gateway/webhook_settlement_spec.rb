require 'spec_helper'

# A signed delivery, parsed and then run through core's jobs as the webhook
# endpoint enqueues them.
RSpec.describe SpreeAdyen::Gateway, 'webhook settlement' do
  use_record_fixtures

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
  let(:order) { spree_orders(:draft) }
  let(:minor_units) { SpreeAdyen::Amounts.to_adyen(order.total, order.currency) }
  let(:amount) { { 'value' => minor_units, 'currency' => order.currency } }

  before { order.fulfillments.each { |fulfillment| fulfillment.update_column(:status, 'ready') } if order.respond_to?(:fulfillments) }

  def open_session(manual_capture:)
    Spree::PaymentSessions::Adyen.create!(
      order: order,
      payment_method: gateway,
      amount: order.total,
      currency: order.currency,
      external_id: 'CS0000000000SESSION',
      external_data: { 'manual_capture' => manual_capture }
    )
  end

  def deliver(name, received_at: Time.current, **overrides)
    result = gateway.parse_webhook_event(
      adyen_webhook(name, merchantAccountCode: gateway.preferred_merchant_account, amount: amount, **overrides), {}
    )
    return if result.nil?

    if result[:payment_session]
      Spree::Payments::HandleWebhookJob.perform_now(
        payment_method_id: gateway.id, action: result[:action].to_s,
        payment_session_id: result[:payment_session].id, metadata: result[:metadata] || {}
      )
    else
      Spree::Payments::HandleModificationWebhookJob.perform_now(
        payment_method_id: gateway.id, action: result[:action].to_s, reference: result[:reference],
        payment_id: result[:payment]&.id, metadata: result[:metadata], received_at: received_at.iso8601
      )
    end
  end

  it 'settles the session from a signed authorisation, with the PSP reference on the payment' do
    session = open_session(manual_capture: true)

    deliver('authorisation')

    payment = session.reload.payment
    expect(payment).to be_pending
    expect(payment.metadata['adyen_psp_reference']).to eq('PSPAUTH000000001')
  end

  context 'with a payment Adyen has only received' do
    let!(:session) { open_session(manual_capture: true) }
    let!(:payment) do
      received = SpreeAdyen::Result.new(psp_reference: 'PSPAUTH000000001', result_code: 'Received',
                                        session_status: 'paymentPending', payments_count: 1)
      session.settle_payment!(captured: false, metadata: received.to_h)
    end

    it 'cannot be captured until the authorisation arrives' do
      expect(payment.can_capture?).to be(false)

      deliver('authorisation')

      expect(payment.reload).to be_pending
      expect(payment.can_capture?).to be(true)
    end

    it 'fails when Adyen refuses it' do
      deliver('authorisation', success: 'false')

      expect(payment.reload).to be_failed
    end

    it 'stays pending when Adyen refuses another attempt on the session' do
      deliver('authorisation', success: 'false', pspReference: 'PSPOTHER00000001')

      expect(payment.reload).to be_pending
    end
  end

  context 'with a held payment that settled authorized before the switch for Adyen capturing it was turned on' do
    let!(:session) { open_session(manual_capture: false) }
    let(:klarna) { { paymentMethod: 'klarna', additionalData: { 'paymentMethodVariant' => 'klarna' } } }

    before do
      deliver('authorisation', **klarna)
      gateway.update!(preferred_held_methods_auto_captured: true)
    end

    it 'stays authorized when Adyen delivers its authorisation again' do
      deliver('authorisation', **klarna)

      payment = session.reload.payment
      expect(payment).to be_pending
      expect(payment.capture_events).to be_empty
    end
  end

  context 'with a payment Adyen had only received when the switch for Adyen capturing it was turned on' do
    let!(:session) { open_session(manual_capture: false) }

    before do
      received = SpreeAdyen::Result.new(psp_reference: 'PSPAUTH000000001', result_code: 'Received',
                                        session_status: 'paymentPending', payments_count: 1)
      session.settle_payment!(captured: false, metadata: received.to_h)
      gateway.update!(preferred_held_methods_auto_captured: true)
    end

    it 'settles as captured when its authorisation arrives' do
      deliver('authorisation', paymentMethod: 'klarna', additionalData: { 'paymentMethodVariant' => 'klarna' })

      expect(session.reload.payment).to be_completed
    end
  end

  context 'with a held payment Adyen authorised after the order was placed' do
    let!(:session) { open_session(manual_capture: false) }
    let!(:payment) do
      received = SpreeAdyen::Result.new(psp_reference: 'PSPAUTH000000001', result_code: 'Received',
                                        session_status: 'paymentPending', payments_count: 1)
      session.settle_payment!(captured: false, metadata: received.to_h).tap { order.update_columns(completed_at: Time.current) }
    end
    let!(:capture) do
      stub_request(:post, "#{AdyenHelpers::CHECKOUT_URL}/payments/PSPAUTH000000001/captures").
        to_return(adyen_json({ 'pspReference' => 'PSPCAPTURE000001', 'status' => 'received' }))
    end

    it 'asks for its capture once, naming the method the pending result left out' do
      deliver('authorisation', paymentMethod: 'klarna', additionalData: { 'paymentMethodVariant' => 'klarna' })

      expect(capture).to have_been_requested.once
      expect(payment.reload).to be_requested
      expect(payment.metadata).to include('adyen_variant' => 'klarna')
      expect(payment.metadata).not_to have_key(Spree::PaymentSessions::Adyen::CAPTURE_DUE)
    end
  end

  # A double charge (SANDBOX-V2-1X): Adyen cannot cancel a session
  # Spree replaced, so a second tab paid it after the order was placed.
  context 'with a second session paid after the order was paid through another' do
    let!(:session) { open_session(manual_capture: false) }
    let!(:refund) do
      stub_request(:post, "#{AdyenHelpers::CHECKOUT_URL}/payments/PSPAUTH000000001/refunds").
        with(body: hash_including('amount' => amount)).
        to_return(adyen_json({ 'pspReference' => 'PSPREFUND0000001', 'status' => 'received' }))
    end

    before do
      allow(Rails.error).to receive(:report)
      Spree::Payment.create!(
        payment_method: spree_payment_methods(:credit_card),
        source: spree_credit_cards(:ready_to_ship),
        response_code: 'BGS-1',
        order: order,
        amount: order.total,
        status: 'completed'
      )
      order.update_columns(completed_at: Time.current)
      session.cancel
    end

    it 'records the payment and asks Adyen to refund it, leaving the order paid' do
      deliver('authorisation')

      payment = session.reload.own_payment
      expect(refund).to have_been_requested.once
      expect(payment).to be_unapplied
      expect(payment.status).to eq('invalid')
      expect(payment.refunds.sole).to have_attributes(status: 'requested', transaction_id: 'PSPREFUND0000001')
      expect(order.reload.payment_total).to eq(order.total)
    end

    it 'asks once when Adyen delivers the authorisation again' do
      deliver('authorisation')
      deliver('authorisation')

      expect(refund).to have_been_requested.once
    end
  end

  context 'with a payment Phases 9 and 10 left waiting' do
    let!(:payment) { adyen_session_payment(gateway: gateway, order: order, status: 'requested', psp_reference: 'PSPAUTH000000001') }

    it 'completes a requested capture on CAPTURE' do
      capture_event = Spree::PaymentCaptureEvent.create!(
        payment: payment,
        status: 'requested',
        transaction_id: 'PSPMODIFICATION1',
        amount: payment.amount
      )

      deliver('capture')

      expect(capture_event.reload).to be_completed
      expect(payment.reload).to be_completed
    end

    it 'voids the payment on CANCELLATION' do
      deliver('cancellation')

      expect(payment.reload).to be_void
    end

    it 'fails a requested refund on REFUND_FAILED' do
      payment.update_columns(status: 'completed')
      refund = Spree::Refund.create!(
        reason: Spree::RefundReason.create!(name: 'Goodwill 1'),
        status: 'requested',
        payment: payment,
        amount: 1,
        transaction_id: 'PSPMODIFICATION1'
      )

      deliver('refund_failed', reason: 'Account closed')

      expect(refund.reload).to have_attributes(status: 'failed', failure_reason: 'Account closed')
    end

    it 'waits for a capture event the capture request has not written yet' do
      payment.update_columns(status: 'processing')

      expect { deliver('capture') }.to have_enqueued_job(Spree::Payments::HandleModificationWebhookJob)
      expect(payment.reload).to be_processing

      capture_event = Spree::PaymentCaptureEvent.create!(
        payment: payment,
        status: 'requested',
        transaction_id: 'PSPMODIFICATION1',
        amount: payment.amount
      )
      payment.update_columns(status: 'requested')
      deliver('capture')

      expect(capture_event.reload).to be_completed
      expect(payment.reload).to be_completed
    end

    it 'records a capture whose answer never reached Spree on the payment it left processing' do
      payment.update_columns(status: 'processing')

      deliver('capture', received_at: 10.minutes.ago)

      expect(payment.capture_events.sole).to have_attributes(status: 'completed', transaction_id: 'PSPMODIFICATION1', amount: order.total)
      expect(payment.reload).to be_completed
    end
  end
end
