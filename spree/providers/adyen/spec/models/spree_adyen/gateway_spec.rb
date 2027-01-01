require 'spec_helper'

RSpec.describe SpreeAdyen::Gateway do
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

  describe 'declarations' do
    it 'asks the operator for five fields and hides the ones configuration writes' do
      keys = described_class.serialized_preference_schema.pluck(:key)

      expect(keys).to contain_exactly(:api_key, :merchant_account, :test_mode, :live_url_prefix, :held_methods_auto_captured)
      %i[client_key hmac_key previous_hmac_key webhook_id].each do |key|
        expect(gateway.preference_internal(key)).to be(true)
      end
    end

    it 'keeps the keys secret' do
      %i[api_key client_key hmac_key previous_hmac_key].each do |key|
        expect(gateway.preference_type(key)).to eq(:password)
      end
    end

    it 'starts in test mode' do
      expect(described_class.new.preferred_test_mode).to be(true)
    end

    it 'requires a live URL prefix only outside test mode' do
      expect(gateway).to be_valid

      gateway.preferred_test_mode = false
      expect(gateway).not_to be_valid
      expect(gateway.errors[:preferred_live_url_prefix]).to be_present

      gateway.preferred_live_url_prefix = '1797a841fbb37ca7-AdyenDemo'
      expect(gateway).to be_valid
    end

    # The library builds the live Checkout host from it.
    it 'refuses a live URL prefix that is not in Adyen\'s shape' do
      gateway.preferred_test_mode = false
      ['target.example/x?', 'abc-def.evil.example', 'abc-def/path', "1797a841fbb37ca7-AdyenDemo\n"].each do |prefix|
        gateway.preferred_live_url_prefix = prefix
        expect(gateway).not_to be_valid, prefix
        expect(gateway.errors[:preferred_live_url_prefix]).to be_present
      end
    end

    it 'leaves a stale live URL prefix alone in test mode' do
      gateway.preferred_live_url_prefix = 'prefix'

      expect(gateway).to be_valid
    end

    it 'takes money amounts, a payment session and saved cards' do
      expect(described_class.accepts_money_amounts).to be(true)
      expect(gateway.session_required?).to be(true)
      expect(gateway.payment_profiles_supported?).to be(true)
    end
  end

  describe 'stored names' do
    it 'loads a payment method row as 5.x left it' do
      row = Spree::PaymentMethod.where(id: gateway.id).pick(:type)

      expect(row).to eq('SpreeAdyen::Gateway')
      expect(Spree::PaymentMethod.find(gateway.id)).to be_a(described_class)
    end

    it 'resolves both session classes by their stored names' do
      expect(gateway.payment_session_class).to eq('Spree::PaymentSessions::Adyen'.constantize)
      expect(gateway.payment_setup_session_class).to eq('Spree::PaymentSetupSessions::Adyen'.constantize)
      expect(Spree::PaymentSessions::Adyen.superclass).to eq(Spree::PaymentSession)
      expect(Spree::PaymentSetupSessions::Adyen.superclass).to eq(Spree::PaymentSetupSession)
    end
  end
end

RSpec.describe SpreeAdyen::Gateway, 'money verbs' do
  use_record_fixtures

  let(:store) { @default_store }
  let(:gateway) do
    SpreeAdyen::Gateway.create!(
      name: 'Adyen 2',
      preferences: { api_key: ENV.fetch('ADYEN_API_KEY', 'adyen_api_key_test'),
                     merchant_account: ENV.fetch('ADYEN_MERCHANT_ACCOUNT', 'SpreeTestECOM'),
                     test_mode: true },
      store: store
    )
  end
  let(:payment) { adyen_session_payment(gateway: gateway) }
  let(:money) { Spree::Money.new(payment.amount, currency: payment.currency) }
  let(:minor_units) { SpreeAdyen::Amounts.to_adyen(payment.amount, payment.currency) }
  let(:captures_url) { "#{AdyenHelpers::CHECKOUT_URL}/payments/PSP0000000000001/captures" }
  let(:cancels_url) { "#{AdyenHelpers::CHECKOUT_URL}/payments/PSP0000000000001/cancels" }
  let(:refunds_url) { "#{AdyenHelpers::CHECKOUT_URL}/payments/PSP0000000000001/refunds" }

  before { allow_any_instance_of(described_class).to receive(:wait_before_retry) }

  def key(action, attempt)
    "spree-#{payment.prefixed_id}-#{action}-#{attempt}"
  end

  # The order number then the key, so staff find Spree's requests in the Customer Area.
  def reference(action, attempt)
    "#{payment.order.number}-#{key(action, attempt)}"
  end

  describe '#capture' do
    it 'requests a capture of the PSP reference and answers requested' do
      stub = stub_request(:post, captures_url).
             with(body: hash_including('merchantAccount' => gateway.preferred_merchant_account,
                                       'amount' => { 'value' => minor_units, 'currency' => payment.currency },
                                       'reference' => reference('capture', 0)),
                  headers: { 'Idempotency-Key' => key('capture', 0), 'X-Api-Key' => gateway.preferred_api_key }).
             to_return(adyen_json({ 'pspReference' => 'CAPTURE00000001', 'status' => 'received' }, status: 201))

      response = gateway.capture(money, payment.response_code, {})

      expect(stub).to have_been_requested.once
      expect(response).to be_success
      expect(response).to be_requested
      expect(response.authorization).to eq(payment.response_code)
      expect(response.reference).to eq('CAPTURE00000001')
    end

    it 'gets a new key once Adyen has answered an earlier attempt' do
      Spree::PaymentCaptureEvent.create!(payment: payment, status: 'failed', transaction_id: 'CAPTURE00000001', amount: 10)
      stub = stub_request(:post, captures_url).with(headers: { 'Idempotency-Key' => key('capture', 1) }).
             to_return(adyen_json({ 'pspReference' => 'CAPTURE00000002' }, status: 201))

      gateway.capture(money, payment.response_code, {})

      expect(stub).to have_been_requested.once
    end

    it 'repeats the key after a capture turned away for its credential, which Adyen never acted on' do
      stub_request(:post, captures_url).with(headers: { 'Idempotency-Key' => key('capture', 0) }).
        to_return(adyen_json({ 'status' => 401, 'errorCode' => '000', 'message' => 'Unauthorized' }, status: 401)).then.
        to_return(adyen_json({ 'pspReference' => 'CAPTURE00000004' }, status: 201))
      # Settled with the card it was paid with, as a real session payment is.
      payment.update_columns(status: 'pending', source_type: 'Spree::CreditCard', source_id: create_credit_card(
        payment_method: gateway
      ).id)

      expect(Spree.payment_capture_workflow.call(payment: payment.reload)).to be_failure
      expect(payment.reload).to be_failed

      expect(Spree.payment_capture_workflow.call(payment: payment.reload)).to be_success
      expect(payment.reload).to be_requested
    end

    it 'repeats the key when a call times out' do
      stub = stub_request(:post, captures_url).with(headers: { 'Idempotency-Key' => key('capture', 0) }).
             to_timeout.then.to_return(adyen_json({ 'pspReference' => 'CAPTURE00000003' }, status: 201))

      expect(gateway.capture(money, payment.response_code, {}).reference).to eq('CAPTURE00000003')
      expect(stub).to have_been_requested.twice
    end

    it 'retries a 5xx twice, then raises that the outcome is unknown' do
      stub = stub_request(:post, captures_url).to_return(adyen_json({ 'message' => 'Internal error' }, status: 500))

      expect { gateway.capture(money, payment.response_code, {}) }.to raise_error(Spree::Core::AmbiguousGatewayError, /did not answer/)
      expect(stub).to have_been_requested.times(3)
    end

    it "fails at once on a refusal, with Adyen's code and message" do
      stub = stub_request(:post, captures_url).
             to_return(adyen_json({ 'status' => 422, 'errorCode' => '167', 'message' => 'Original pspReference required for this operation' },
                                  status: 422))

      expect { gateway.capture(money, payment.response_code, {}) }.
        to raise_error(Spree::Core::GatewayError, 'Adyen refused the request: Original pspReference required for this operation (167)')
      expect(stub).to have_been_requested.once
    end

    it 'gets a new key after Adyen refused an attempt, rather than its old refusal' do
      stub_request(:post, captures_url).with(headers: { 'Idempotency-Key' => key('capture', 0) }).
        to_return(adyen_json({ 'errorCode' => '167', 'message' => 'Refused' }, status: 422))
      retried = stub_request(:post, captures_url).with(headers: { 'Idempotency-Key' => key('capture', 1) }).
                to_return(adyen_json({ 'pspReference' => 'CAPTURE00000005' }, status: 201))

      expect { gateway.capture(money, payment.response_code, {}) }.to raise_error(Spree::Core::GatewayError)
      expect(gateway.capture(money, payment.response_code, {}).reference).to eq('CAPTURE00000005')
      expect(retried).to have_been_requested.once
    end

    it 'logs a status line, never a body' do
      stub_request(:post, captures_url).to_return(adyen_json({ 'pspReference' => 'CAPTURE00000004' }, status: 201))
      allow(Rails.logger).to receive(:info)

      gateway.capture(money, payment.response_code, {})

      expect(Rails.logger).to have_received(:info).with('[spree_adyen] capture 201')
      expect(Rails.logger).not_to have_received(:info).with(/merchantAccount|CAPTURE00000004/)
    end

    it 'refuses a payment without a PSP reference, naming the Customer Area' do
      payment.external_references.destroy_all

      expect { gateway.capture(money, payment.response_code, {}) }.to raise_error(Spree::Core::GatewayError, /Customer Area/)
    end

    it 'refuses a payment Adyen has not authorised, without asking Adyen' do
      payment.update_columns(status: 'failed', metadata: payment.metadata.merge(Spree::PaymentSessions::Adyen::AWAITING_AUTHORISATION => true))

      expect { gateway.capture(money, payment.response_code, {}) }.to raise_error(Spree::Core::GatewayError, /not authorised/)
      expect(a_request(:post, captures_url)).not_to have_been_made
    end
  end

  describe '#void' do
    it 'requests a cancel, records its reference and answers requested' do
      stub = stub_request(:post, cancels_url).
             with(body: hash_including('reference' => reference('cancel', 0)), headers: { 'Idempotency-Key' => key('cancel', 0) }).
             to_return(adyen_json({ 'pspReference' => 'CANCEL000000001', 'status' => 'received' }, status: 201))

      response = gateway.void(payment.response_code, nil, {})

      expect(stub).to have_been_requested.once
      expect(response).to be_requested
      expect(payment.reload.metadata['adyen_cancel_references']).to eq(['CANCEL000000001'])
    end

    it 'gets a new key after a recorded cancel' do
      payment.update_columns(metadata: payment.metadata.merge('adyen_cancel_references' => ['CANCEL000000001']))
      stub = stub_request(:post, cancels_url).with(headers: { 'Idempotency-Key' => key('cancel', 1) }).
             to_return(adyen_json({ 'pspReference' => 'CANCEL000000002' }, status: 201))

      gateway.void(payment.response_code, nil, {})

      expect(stub).to have_been_requested.once
    end

    it 'refuses a payment without a PSP reference' do
      payment.external_references.destroy_all

      expect { gateway.void(payment.response_code, nil, {}) }.to raise_error(Spree::Core::GatewayError, /PSP reference/)
    end
  end

  describe '#credit' do
    let(:payment) { adyen_session_payment(gateway: gateway, status: 'completed') }

    it 'requests a refund keyed on the refunds before it, and answers requested with its reference' do
      create_refund(transaction_id: 'refund-1', payment: payment, amount: 1)
      refund = create_refund(
        reason: Spree::RefundReason.create!(name: 'Goodwill 2'),
        status: 'requested',
        payment: payment,
        amount: 2,
        transaction_id: nil
      )
      stub = stub_request(:post, refunds_url).
             with(body: hash_including('amount' => { 'value' => SpreeAdyen::Amounts.to_adyen(2, payment.currency), 'currency' => payment.currency },
                                       'reference' => reference('refund', 1)),
                  headers: { 'Idempotency-Key' => key('refund', 1) }).
             to_return(adyen_json({ 'pspReference' => 'REFUND000000001', 'status' => 'received' }, status: 201))

      response = gateway.credit(Spree::Money.new(2, currency: payment.currency), nil, payment.response_code, originator: refund)

      expect(stub).to have_been_requested.once
      expect(response).to be_requested
      expect(response.authorization).to eq('REFUND000000001')
    end

    it 'refuses another refund while one is unanswered, then moves to a fresh key once it is settled' do
      unanswered = create_refund(status: 'requested', payment: payment, amount: 1, transaction_id: nil)
      stub_request(:post, refunds_url).with(headers: { 'Idempotency-Key' => key('refund', 0) }).
        to_return(adyen_json({ 'message' => 'Internal error' }, status: 500))

      expect do
        gateway.credit(Spree::Money.new(1, currency: payment.currency), nil, payment.response_code, originator: unanswered)
      end.to raise_error(Spree::Core::AmbiguousGatewayError)

      refund = create_refund(
        reason: Spree::RefundReason.create!(name: 'Goodwill 4'),
        status: 'requested',
        payment: payment.reload,
        amount: 2,
        transaction_id: nil
      )
      WebMock.reset!
      expect do
        gateway.credit(Spree::Money.new(2, currency: payment.currency), nil, payment.response_code, originator: refund)
      end.to raise_error(Spree::Core::GatewayError, I18n.t('spree.adyen.errors.refund_unanswered'))
      expect(a_request(:post, refunds_url)).not_to have_been_made

      # Staff found Adyen refused it: settled as failed, the next refund goes
      # out on a key past the unanswered one.
      unanswered.update_columns(status: 'failed')
      stub = stub_request(:post, refunds_url).with(headers: { 'Idempotency-Key' => key('refund', 1) }).
             to_return(adyen_json({ 'pspReference' => 'REFUND000000004' }, status: 201))

      gateway.credit(Spree::Money.new(2, currency: payment.currency), nil, payment.reload.response_code, originator: refund)

      expect(stub).to have_been_requested.once
    end

    it 'counts a refused refund once while it is still requested, so later refunds keep distinct keys' do
      # Refund A: Adyen refused it and the refusal is counted, but core has not
      # marked it failed yet. Refund B, sent meanwhile, is held back.
      refused = create_refund(status: 'requested', payment: payment, amount: 1, transaction_id: nil)
      payment.update_columns(metadata: payment.metadata.merge('adyen_refusals' => { 'refund' => 1 }))

      second = create_refund(reason: Spree::RefundReason.create!(name: 'Goodwill 5'), status: 'requested',
                             payment: payment, amount: 2, transaction_id: nil)
      expect do
        gateway.credit(Spree::Money.new(2, currency: payment.currency), nil, payment.response_code, originator: second)
      end.to raise_error(Spree::Core::GatewayError, I18n.t('spree.adyen.errors.refund_unanswered'))
      second.update_columns(status: 'failed')

      refused.update_columns(status: 'failed')
      third = create_refund(reason: Spree::RefundReason.create!(name: 'Goodwill 6'), status: 'requested',
                            payment: payment, amount: 3, transaction_id: nil)
      third_stub = stub_request(:post, refunds_url).with(headers: { 'Idempotency-Key' => key('refund', 1) }).
                   to_return(adyen_json({ 'pspReference' => 'REFUND000000006' }, status: 201))
      gateway.credit(Spree::Money.new(3, currency: payment.currency), nil, payment.response_code, originator: third)

      expect(third_stub).to have_been_requested.once
    end

    it 'raises the unknown outcome even when recording it fails' do
      refund = create_refund(status: 'requested', payment: payment, amount: 1, transaction_id: nil)
      stub_request(:post, refunds_url).to_return(adyen_json({ 'message' => 'Internal error' }, status: 500))
      allow(gateway).to receive(:count_refusal).and_raise(ActiveRecord::ConnectionTimeoutError)
      allow(Rails.error).to receive(:report)

      expect do
        gateway.credit(Spree::Money.new(1, currency: payment.currency), nil, payment.response_code, originator: refund)
      end.to raise_error(Spree::Core::AmbiguousGatewayError)
      expect(Rails.error).to have_received(:report).
        with(instance_of(ActiveRecord::ConnectionTimeoutError), hash_including(source: 'spree.adyen'))
    end

    it 'adds an unknown outcome to a count another refund raised meanwhile, rather than overwriting it' do
      refund = create_refund(status: 'requested', payment: payment, amount: 1, transaction_id: nil)
      stub_request(:post, refunds_url).to_return do
        Spree::Payment.where(id: payment.id).update_all(metadata: payment.metadata.merge('adyen_refusals' => { 'refund' => 1 }))
        adyen_json({ 'message' => 'Internal error' }, status: 500)
      end
      # Re-read under the row lock, not from the copy loaded when the call began.
      expect_any_instance_of(Spree::Payment).to receive(:with_lock).and_call_original

      expect do
        gateway.credit(Spree::Money.new(1, currency: payment.currency), nil, payment.response_code, originator: refund)
      end.to raise_error(Spree::Core::AmbiguousGatewayError)
      expect(payment.reload.metadata.dig('adyen_refusals', 'refund')).to eq(2)
    end

    it 'repeats the key of a refund retried after a timeout' do
      refund = create_refund(
        reason: Spree::RefundReason.create!(name: 'Goodwill 3'),
        status: 'requested',
        payment: payment,
        amount: 2,
        transaction_id: nil
      )
      stub = stub_request(:post, refunds_url).with(headers: { 'Idempotency-Key' => key('refund', 0) }).
             to_timeout.then.to_return(adyen_json({ 'pspReference' => 'REFUND000000002' }, status: 201))

      gateway.credit(Spree::Money.new(2, currency: payment.currency), nil, payment.response_code, originator: refund)

      expect(stub).to have_been_requested.twice
    end
  end

  describe '#cancel' do
    it 'voids an uncaptured payment' do
      stub_request(:post, cancels_url).to_return(adyen_json({ 'pspReference' => 'CANCEL000000003' }, status: 201))

      expect(gateway.cancel(payment.response_code, payment)).to be_requested
    end

    it 'refunds a completed payment through the refund workflow' do
      payment.update_columns(status: 'completed')
      stub_request(:post, refunds_url).to_return(adyen_json({ 'pspReference' => 'REFUND000000003' }, status: 201))

      expect(gateway.cancel(payment.response_code, payment)).to be_requested
      expect(payment.refunds.sole).to be_requested
    end

    it 'keeps the money of a completed payment when asked' do
      payment.update_columns(status: 'completed')

      expect(gateway.cancel(payment.response_code, payment, refund: false)).not_to be_requested
      expect(payment.refunds).to be_empty
    end
  end

  describe '#remove_payment_source' do
    let(:customer) { spree_customers(:jane) }
    let(:card) do
      create_credit_card(
        payment_method: gateway,
        customer: customer,
        gateway_customer_profile_id: "customer_#{customer.id}",
        gateway_payment_profile_id: 'TOKEN0000000001'
      )
    end
    let(:stored_url) do
      "#{AdyenHelpers::CHECKOUT_URL}/storedPaymentMethods/TOKEN0000000001?merchantAccount=#{gateway.preferred_merchant_account}" \
        "&shopperReference=customer_#{customer.id}"
    end

    it 'deletes the card from what Adyen stores for the shopper' do
      stub = stub_request(:delete, stored_url).to_return(status: 204)

      gateway.remove_payment_source(card)

      expect(stub).to have_been_requested
    end

    it 'counts a card Adyen no longer holds as deleted' do
      stub_request(:delete, stored_url).
        to_return(adyen_json({ 'status' => 422, 'errorCode' => '803', 'message' => 'PaymentDetail not found' }, status: 422))

      expect { gateway.remove_payment_source(card) }.not_to raise_error
    end

    it "raises Adyen's other refusals, so the job asks again" do
      stub_request(:delete, stored_url).
        to_return(adyen_json({ 'status' => 422, 'errorCode' => '000', 'message' => 'Unknown' }, status: 422))

      expect { gateway.remove_payment_source(card) }.to raise_error(Spree::Core::GatewayError, /Unknown/)
    end

    it 'keeps a token another saved card of the shopper still uses' do
      stub = stub_request(:delete, stored_url).to_return(status: 204)
      create_credit_card(
        payment_method: gateway,
        customer: customer,
        gateway_customer_profile_id: "customer_#{customer.id}",
        gateway_payment_profile_id: 'TOKEN0000000001'
      )

      gateway.remove_payment_source(card)

      expect(stub).not_to have_been_requested
    end

    it 'keeps a token a saved card of another Adyen method on the account still uses' do
      stub = stub_request(:delete, stored_url).to_return(status: 204)
      other = SpreeAdyen::Gateway.create!(
        name: 'Adyen 3',
        preferences: { api_key: ENV.fetch('ADYEN_API_KEY', 'adyen_api_key_test'),
                       merchant_account: ENV.fetch('ADYEN_MERCHANT_ACCOUNT', 'SpreeTestECOM'), test_mode: true },
        store: store
      )
      create_credit_card(
        payment_method: other,
        customer: customer,
        gateway_customer_profile_id: "customer_#{customer.id}",
        gateway_payment_profile_id: 'TOKEN0000000001'
      )

      gateway.remove_payment_source(card)

      expect(stub).not_to have_been_requested
    end

    it 'deletes a token that only cards of other accounts or providers carry' do
      stub = stub_request(:delete, stored_url).to_return(status: 204)
      [Spree::Gateway::Bogus.create!(
        name: 'Credit Card 1'
      ), SpreeAdyen::Gateway.create!(
        name: 'Adyen 4',
        preferences: { api_key: ENV.fetch('ADYEN_API_KEY', 'adyen_api_key_test'), merchant_account: 'OtherAccount', test_mode: true },
        store: store
      )].each do |other|
        create_credit_card(
          payment_method: other,
          customer: customer,
          gateway_customer_profile_id: "customer_#{customer.id}",
          gateway_payment_profile_id: 'TOKEN0000000001'
        )
      end

      gateway.remove_payment_source(card)

      expect(stub).to have_been_requested
    end

    it 'asks nothing for a card Adyen never stored' do
      card.update_columns(gateway_customer_profile_id: nil)

      expect { gateway.remove_payment_source(card) }.not_to raise_error
    end
  end

  describe '#authorize' do
    it 'answers with the session id and makes no call' do
      response = gateway.authorize(money, nil, payment_prefixed_id: payment.prefixed_id)

      expect(response).to be_success
      expect(response.authorization).to eq(payment.response_code)
    end

    it 'refuses a payment with no session' do
      loose = create_payment(
        order: spree_orders(:placed),
        payment_method: gateway,
        response_code: 'NOSESSION',
        source: nil,
        skip_source_requirement: true
      )

      response = gateway.purchase(money, nil, payment_prefixed_id: loose.prefixed_id)

      expect(response).not_to be_success
      expect(response.message).to eq('Adyen payments are taken through a payment session.')
    end
  end

  # Staff add a payment with a saved card from the admin, which no checkout
  # session ever backed. Adyen's answers are written from its documentation.
  describe 'a payment staff add with a saved card' do
    let(:payments_url) { "#{AdyenHelpers::CHECKOUT_URL}/payments" }
    let(:order) { spree_orders(:draft).tap { |order| order.update!(customer: spree_customers(:jane)) } }
    let(:card) do
      create_credit_card(
        payment_method: gateway,
        customer: order.customer,
        gateway_payment_profile_id: 'STORED1',
        gateway_customer_profile_id: 'shopper_1'
      )
    end
    let(:staff_payment) do
      create_payment(
        payment_method: gateway,
        order: order,
        source: card,
        amount: order.total,
        status: 'checkout',
        response_code: nil
      )
    end
    let(:amount) { { 'value' => SpreeAdyen::Amounts.to_adyen(order.total, order.currency), 'currency' => order.currency } }
    let(:charge_key) { "spree-#{staff_payment.prefixed_id}-authorise-0" }

    def authorised(psp_reference = 'PSPCHARGE0000001')
      adyen_json({ 'resultCode' => 'Authorised', 'pspReference' => psp_reference, 'amount' => amount,
                   'merchantReference' => "#{order.number}-#{charge_key}", 'paymentMethod' => { 'type' => 'scheme', 'brand' => 'visa' } })
    end

    def refused(reason: 'Not enough balance', code: '12')
      adyen_json({ 'resultCode' => 'Refused', 'pspReference' => 'PSPREFUSED000001', 'refusalReason' => reason, 'refusalReasonCode' => code })
    end

    it 'is added without asking Adyen to save the card again' do
      expect { staff_payment.create_payment_profile }.not_to raise_error
    end

    it 'says it can charge a saved card with no shopper present' do
      expect(gateway.unattended_payments_supported?).to be(true)
    end

    it 'charges the stored card as an unscheduled card-on-file payment, held for capture' do
      stub = stub_request(:post, payments_url).
             with(body: hash_including(
               'merchantAccount' => gateway.preferred_merchant_account,
               'amount' => amount,
               'reference' => "#{order.number}-#{charge_key}",
               'paymentMethod' => { 'type' => 'scheme', 'storedPaymentMethodId' => 'STORED1' },
               'shopperReference' => 'shopper_1',
               'shopperInteraction' => 'ContAuth',
               'recurringProcessingModel' => 'UnscheduledCardOnFile',
               'authenticationData' => { 'attemptAuthentication' => 'never' },
               'additionalData' => { 'manualCapture' => 'true' },
               'returnUrl' => store.formatted_url_or_custom_domain
             ), headers: { 'Idempotency-Key' => charge_key }).
             to_return(authorised)

      result = Spree.payment_process_workflow.call(payment: staff_payment.reload, action: :authorize)

      expect(stub).to have_been_requested.once
      expect(result).to be_success
      expect(staff_payment.reload).to be_pending
      expect(staff_payment.response_code).to eq('PSPCHARGE0000001')
      expect(staff_payment.external_id_for('adyen')).to eq('PSPCHARGE0000001')
      expect(staff_payment.metadata).to include('adyen_variant' => 'visa')
    end

    it 'records the card checks Adyen reports for the charge' do
      checks = { 'avsResult' => '7 Both postal code and address match', 'cvcResult' => '6 No CVC/CVV provided' }
      body = JSON.parse(authorised[:body]).merge('additionalData' => checks)
      stub_request(:post, payments_url).to_return(authorised.merge(body: body.to_json))

      Spree.payment_process_workflow.call(payment: staff_payment.reload, action: :authorize)

      expect(staff_payment.reload).to have_attributes(avs_response: 'Y', cvv_response_code: nil)
    end

    it 'takes the money at once for a purchase, whatever capture delay the account has' do
      stub = stub_request(:post, payments_url).
             with { |request| JSON.parse(request.body).then { |body| body['captureDelayHours'].zero? && !body.key?('additionalData') } }.
             to_return(authorised)

      result = Spree.payment_process_workflow.call(payment: staff_payment.reload, action: :purchase)

      expect(stub).to have_been_requested.once
      expect(result).to be_success
      expect(staff_payment.reload).to be_completed
      # Under the PSP reference, so a late CAPTURE_FAILED finds the capture.
      expect(staff_payment.capture_events.sole).to have_attributes(status: 'completed', transaction_id: 'PSPCHARGE0000001')
    end

    it 'is authorized, then asked to be captured, when captured on an order already placed on a method that captures later' do
      allow_any_instance_of(described_class).to receive(:capture_at_checkout?).and_return(false)
      stub_request(:post, payments_url).to_return(authorised)
      capture = stub_request(:post, "#{payments_url}/PSPCHARGE0000001/captures").
                to_return(adyen_json({ 'pspReference' => 'CAPTURE00000009', 'status' => 'received' }, status: 201))

      result = Spree.payment_capture_workflow.call(payment: staff_payment.reload)

      expect(capture).to have_been_requested.once
      expect(result).to be_success
      expect(staff_payment.reload).to be_requested
      expect(staff_payment.capture_events.sole).to have_attributes(status: 'requested', transaction_id: 'CAPTURE00000009')
    end

    it 'fails with the reason Adyen gives for a refusal, and the next attempt gets a new key' do
      stub_request(:post, payments_url).with(headers: { 'Idempotency-Key' => charge_key }).to_return(refused)
      retried = stub_request(:post, payments_url).
                with(headers: { 'Idempotency-Key' => "spree-#{staff_payment.prefixed_id}-authorise-1" }).to_return(authorised)

      result = Spree.payment_process_workflow.call(payment: staff_payment.reload, action: :authorize)

      expect(result).to be_failure
      expect(result.error.value.to_s).to eq('Adyen refused the payment: Not enough balance')
      expect(staff_payment.reload).to be_failed
      expect(staff_payment.failure_kind).to eq('insufficient_funds')
      expect(staff_payment.metadata['gateway_processing_errors']).
        to eq([{ 'message' => 'Adyen refused the payment: Not enough balance', 'code' => '12' }])
      expect(staff_payment.response_code).to be_nil

      expect(Spree.payment_process_workflow.call(payment: staff_payment.reload, action: :authorize)).to be_success
      expect(retried).to have_been_requested.once
    end

    it 'fails with a message for staff when the bank wants the shopper to confirm' do
      stub_request(:post, payments_url).to_return(refused(reason: 'Authentication required', code: '38'))

      result = Spree.payment_process_workflow.call(payment: staff_payment.reload, action: :authorize)

      expect(result.error.value.to_s).to eq('The bank needs the shopper to confirm this payment. Ask them to pay through the checkout.')
      expect(staff_payment.reload).to be_failed
      expect(staff_payment.failure_kind).to eq('authentication_required')
    end

    it 'fails the same way when 3D Secure was not done' do
      stub_request(:post, payments_url).to_return(refused(reason: '3D Not Authenticated', code: '11'))

      result = Spree.payment_process_workflow.call(payment: staff_payment.reload, action: :authorize)

      expect(result.error.value.to_s).to eq('The bank needs the shopper to confirm this payment. Ask them to pay through the checkout.')
      expect(staff_payment.reload.failure_kind).to eq('authentication_failed')
    end

    {
      '2' => 'declined', # Refused, with no reason
      '6' => 'expired_card',
      '8' => 'incorrect_number',
      '24' => 'incorrect_cvc',
      '25' => 'source_invalid', # Restricted Card
      '26' => 'authorization_revoked',
      '31' => 'fraud_suspected',
      '46' => 'source_invalid', # blocked by Adyen to prevent excessive retry fees
      '50' => 'authorization_revoked' # Token Revoked
    }.each do |code, kind|
      it "records refusal code #{code} as #{kind}" do
        stub_request(:post, payments_url).to_return(refused(reason: 'Refused', code: code))

        Spree.payment_process_workflow.call(payment: staff_payment.reload, action: :authorize)

        expect(staff_payment.reload).to have_attributes(status: 'failed', failure_kind: kind)
      end
    end

    it 'fails the same way when Adyen answers with an action for the shopper' do
      stub_request(:post, payments_url).
        to_return(adyen_json({ 'resultCode' => 'RedirectShopper', 'action' => { 'type' => 'redirect', 'url' => 'https://example.com/3ds' } }))

      result = Spree.payment_process_workflow.call(payment: staff_payment.reload, action: :authorize)

      expect(result.error.value.to_s).to eq('The bank needs the shopper to confirm this payment. Ask them to pay through the checkout.')
      expect(staff_payment.reload.metadata.dig('adyen_refusals', 'authorise')).to eq(1)
      expect(staff_payment.failure_kind).to eq('action_required')
    end

    it 'fails and keeps the key when Adyen has only received the payment, so a retry cannot charge twice' do
      stub = stub_request(:post, payments_url).with(headers: { 'Idempotency-Key' => charge_key }).
             to_return(adyen_json({ 'resultCode' => 'Received', 'pspReference' => 'PSPRECEIVED00001' }))

      2.times do
        result = Spree.payment_process_workflow.call(payment: staff_payment.reload, action: :authorize)

        expect(result.error.value.to_s).to eq(
          'Adyen received this payment but has not confirmed it (Received). Check it in your Adyen Customer Area before charging again.'
        )
        expect(staff_payment.reload).to be_failed
      end
      expect(stub).to have_been_requested.twice
      expect(staff_payment.metadata).not_to have_key('adyen_refusals')
    end

    it 'fails and keeps the key when Adyen does not answer' do
      allow_any_instance_of(described_class).to receive(:wait_before_retry)
      stub = stub_request(:post, payments_url).with(headers: { 'Idempotency-Key' => charge_key }).to_timeout

      result = Spree.payment_process_workflow.call(payment: staff_payment.reload, action: :authorize)

      expect(result.error.value.to_s).to start_with('Adyen did not answer')
      expect(staff_payment.reload).to be_failed
      expect(stub).to have_been_requested.times(3)
      expect(staff_payment.metadata).not_to have_key('adyen_refusals')
    end

    it 'fails and keeps the key when Adyen is still working on an earlier request with it' do
      stub_request(:post, payments_url).with(headers: { 'Idempotency-Key' => charge_key }).
        to_return(adyen_json({ 'status' => 422, 'errorCode' => '704', 'message' => 'request already processed or in progress',
                               'errorType' => 'validation' }, status: 422))

      result = Spree.payment_process_workflow.call(payment: staff_payment.reload, action: :authorize)

      expect(result.error.value.to_s).to eq('Adyen refused the request: request already processed or in progress (704)')
      expect(staff_payment.reload).to be_failed
      expect(staff_payment.metadata).not_to have_key('adyen_refusals')
    end

    it 'refuses a retry that asks for another capture setting while the first attempt is unanswered' do
      allow_any_instance_of(described_class).to receive(:wait_before_retry)
      stub = stub_request(:post, payments_url).with(headers: { 'Idempotency-Key' => charge_key }).to_timeout.times(3).then.to_return(authorised)
      Spree.payment_process_workflow.call(payment: staff_payment.reload, action: :purchase)

      result = Spree.payment_process_workflow.call(payment: staff_payment.reload, action: :authorize)

      expect(result.error.value.to_s).to start_with('Adyen was asked to take this payment and has not answered. Capture it')
      expect(stub).to have_been_requested.times(3)
      # Neither the lost answer nor the guard is a refusal by Adyen.
      expect(staff_payment.reload.gateway_processing_error_messages).to be_empty

      expect(Spree.payment_process_workflow.call(payment: staff_payment.reload, action: :purchase)).to be_success
      expect(staff_payment.reload).to be_completed
    end

    it 'gets the answer to an unanswered purchase when staff capture it from the admin' do
      allow_any_instance_of(described_class).to receive(:wait_before_retry)
      allow_any_instance_of(described_class).to receive(:capture_at_checkout?).and_return(true)
      stub = stub_request(:post, payments_url).with(headers: { 'Idempotency-Key' => charge_key }).
             to_timeout.times(3).then.to_return(authorised)
      Spree.payment_process_workflow.call(payment: staff_payment.reload)

      result = Spree.payment_capture_workflow.call(payment: staff_payment.reload)

      expect(result).to be_success
      expect(stub).to have_been_requested.times(4)
      expect(staff_payment.reload).to be_completed
      expect(a_request(:post, %r{/captures})).not_to have_been_made
    end

    it 'asks a retry for the amount its unanswered attempt asked for, so the key gets the same request' do
      allow_any_instance_of(described_class).to receive(:wait_before_retry)
      first = amount['value']
      stub = stub_request(:post, payments_url).with(headers: { 'Idempotency-Key' => charge_key }).
             to_timeout.times(3).then.to_return(authorised)
      Spree.payment_process_workflow.call(payment: staff_payment.reload, action: :authorize)
      staff_payment.update_columns(amount: staff_payment.amount - 1)

      result = Spree.payment_process_workflow.call(payment: staff_payment.reload, action: :authorize)

      expect(result).to be_success
      expect(a_request(:post, payments_url).with { |request| JSON.parse(request.body).dig('amount', 'value') == first }).to have_been_made.times(4)
      expect(stub).to have_been_requested.times(4)
    end

    it 'does not keep a lost answer as a refusal by Adyen' do
      allow_any_instance_of(described_class).to receive(:wait_before_retry)
      stub_request(:post, payments_url).to_timeout

      Spree.payment_process_workflow.call(payment: staff_payment.reload, action: :authorize)

      expect(staff_payment.reload).to be_failed
      expect(staff_payment.gateway_processing_error_messages).to be_empty
    end

    it 'asks Adyen to capture money it only holds when that payment is purchased, and charges nothing again' do
      charge = stub_request(:post, payments_url).to_return(authorised)
      capture = stub_request(:post, "#{payments_url}/PSPCHARGE0000001/captures").
                to_return(adyen_json({ 'pspReference' => 'CAPTURE00000009', 'status' => 'received' }, status: 201))
      Spree.payment_process_workflow.call(payment: staff_payment.reload, action: :authorize)

      result = Spree.payment_process_workflow.call(payment: staff_payment.reload, action: :purchase)

      expect(result).to be_success
      expect(charge).to have_been_requested.once
      expect(capture).to have_been_requested.once
      expect(staff_payment.reload).to be_requested
      expect(staff_payment.capture_events.sole).to have_attributes(status: 'requested', transaction_id: 'CAPTURE00000009')
    end

    it 'does not fail a held payment whose capture request for a purchase got no answer' do
      allow_any_instance_of(described_class).to receive(:wait_before_retry)
      stub_request(:post, payments_url).to_return(authorised)
      stub_request(:post, "#{payments_url}/PSPCHARGE0000001/captures").to_timeout
      Spree.payment_process_workflow.call(payment: staff_payment.reload, action: :authorize)

      result = Spree.payment_process_workflow.call(payment: staff_payment.reload, action: :purchase)

      expect(result.error.value.to_s).to start_with('Adyen did not answer')
      expect(staff_payment.reload).to be_processing
      expect(staff_payment.capture_events).to be_empty
    end

    it 'keeps the key when a retry is turned away for its credential, which says nothing of the first attempt' do
      allow_any_instance_of(described_class).to receive(:wait_before_retry)
      stub_request(:post, payments_url).with(headers: { 'Idempotency-Key' => charge_key }).
        to_timeout.times(3).then.to_return(adyen_json({ 'status' => 401, 'errorCode' => '000', 'message' => 'HTTP Status Response - Unauthorized' },
                                                      status: 401))
      2.times { Spree.payment_process_workflow.call(payment: staff_payment.reload, action: :authorize) }

      expect(staff_payment.reload).to be_failed
      expect(staff_payment.metadata).not_to have_key('adyen_refusals')
    end

    describe 'another payment on an order whose first charge Adyen never answered' do
      let(:second_payment) do
        create_payment(
          payment_method: gateway,
          order: order,
          source: card,
          amount: order.total,
          status: 'checkout',
          response_code: nil
        )
      end

      before do
        allow_any_instance_of(described_class).to receive(:wait_before_retry)
        stub_request(:post, payments_url).with(headers: { 'Idempotency-Key' => charge_key }).to_timeout.times(3).then.to_return(refused)
        Spree.payment_process_workflow.call(payment: staff_payment.reload, action: :authorize)
      end

      it 'is not charged, since its new key could take the money a second time' do
        result = Spree.payment_process_workflow.call(payment: second_payment.reload, action: :authorize)

        expect(result.error.value.to_s).to start_with("Payment #{staff_payment.number} on this order was sent to Adyen")
        expect(second_payment.reload).to be_failed
        expect(a_request(:post, payments_url)).to have_been_made.times(3)
      end

      it 'does not hold back a retry of a payment that is itself unanswered' do
        second_payment.update_columns(status: 'failed', metadata: { 'adyen_charge_sent' => { 'attempt' => 0, 'capture' => false } })

        result = Spree.payment_process_workflow.call(payment: staff_payment.reload, action: :authorize)

        expect(result.error.value.to_s).to eq('Adyen refused the payment: Not enough balance')
        expect(a_request(:post, payments_url)).to have_been_made.times(4)
      end

      it 'is not charged through another Adyen method of the store either' do
        other_method = SpreeAdyen::Gateway.create!(
          name: 'Adyen 5',
          preferences: { api_key: ENV.fetch('ADYEN_API_KEY', 'adyen_api_key_test'),
                         merchant_account: ENV.fetch('ADYEN_MERCHANT_ACCOUNT', 'SpreeTestECOM'), test_mode: true },
          store: store
        )
        other_card = create_credit_card(
          payment_method: other_method,
          customer: order.customer,
          gateway_payment_profile_id: 'STORED2',
          gateway_customer_profile_id: 'shopper_1'
        )
        other = create_payment(
          payment_method: other_method,
          order: order,
          source: other_card,
          amount: order.total,
          status: 'checkout',
          response_code: nil
        )

        result = Spree.payment_process_workflow.call(payment: other.reload, action: :authorize)

        expect(result.error.value.to_s).to start_with("Payment #{staff_payment.number} on this order was sent to Adyen")
      end

      it 'is charged once Adyen has answered the first one' do
        Spree.payment_process_workflow.call(payment: staff_payment.reload, action: :authorize)
        second = stub_request(:post, payments_url).
                 with(headers: { 'Idempotency-Key' => "spree-#{second_payment.prefixed_id}-authorise-0" }).to_return(authorised('PSPCHARGE0000003'))

        expect(Spree.payment_process_workflow.call(payment: second_payment.reload, action: :authorize)).to be_success
        expect(second).to have_been_requested.once
      end
    end

    it 'does not record an authorisation for another amount, which a retried key can return' do
      other = amount.merge('value' => amount['value'] + 100)
      stub_request(:post, payments_url).
        to_return(adyen_json({ 'resultCode' => 'Authorised', 'pspReference' => 'PSPCHARGE0000001', 'amount' => other }))

      result = Spree.payment_process_workflow.call(payment: staff_payment.reload, action: :authorize)

      expect(result.error.value.to_s).to match(/\AAdyen authorised .+ for a payment of .+, so it was not recorded/)
      expect(staff_payment.reload).to be_failed
      expect(staff_payment.external_references).to be_empty
    end

    it 'passes on what Adyen says about a card it no longer stores' do
      stub_request(:post, payments_url).
        to_return(adyen_json({ 'status' => 422, 'errorCode' => '803', 'message' => 'PaymentDetail not found', 'errorType' => 'validation' },
                             status: 422))

      result = Spree.payment_process_workflow.call(payment: staff_payment.reload, action: :authorize)

      expect(result.error.value.to_s).to eq('Adyen refused the request: PaymentDetail not found (803)')
      expect(staff_payment.reload).to be_failed
      expect(staff_payment.failure_kind).to eq('source_invalid')
    end

    describe 'a card that is no longer right for the order' do
      after { expect(a_request(:post, payments_url)).not_to have_been_made }

      def refusal
        Spree.payment_process_workflow.call(payment: staff_payment.reload, action: :authorize).error.value.to_s
      end

      it 'is refused when Adyen never stored it' do
        card.update_columns(gateway_payment_profile_id: nil)

        expect(refusal).to eq("Adyen can only charge a card saved to the order customer's account.")
        expect(staff_payment.reload).to have_attributes(status: 'failed', failure_kind: 'source_invalid')
      end

      it 'is refused without a shopper reference' do
        card.update_columns(gateway_customer_profile_id: nil)

        expect(refusal).to eq("Adyen can only charge a card saved to the order customer's account.")
      end

      it 'is refused once the order belongs to another customer' do
        staff_payment
        order.update_columns(customer_id: spree_customers(:sam).id)

        expect(refusal).to eq("Adyen can only charge a card saved to the order customer's account.")
      end

      it 'is refused once the customer removed it' do
        staff_payment
        card.update_columns(deleted_at: Time.current)

        expect(refusal).to eq("Adyen can only charge a card saved to the order customer's account.")
      end

      it 'is refused on a retry too' do
        staff_payment.update_columns(status: 'failed')
        order.update_columns(customer_id: spree_customers(:sam).id)

        expect(refusal).to eq("Adyen can only charge a card saved to the order customer's account.")
      end
    end

    it 'authorizes again what a partial capture leaves, which Adyen cancels' do
      stub_request(:post, payments_url).with(headers: { 'Idempotency-Key' => charge_key }).to_return(authorised)
      stub_request(:post, "#{payments_url}/PSPCHARGE0000001/captures").
        to_return(adyen_json({ 'pspReference' => 'CAPTURE00000009', 'status' => 'received' }, status: 201))
      remainder_charge = stub_request(:post, payments_url).
                         with { |request| request.headers['Idempotency-Key'] != charge_key }.
                         to_return(adyen_json({ 'resultCode' => 'Authorised', 'pspReference' => 'PSPCHARGE0000002' }))
      Spree.payment_capture_workflow.call(payment: staff_payment.reload, amount: BigDecimal('10'))

      Spree.payments_handle_modification_webhook_workflow.call(
        payment_method: gateway, action: :capture_succeeded, record: staff_payment.capture_events.sole
      )

      expect(remainder_charge).to have_been_requested.once
      remainder = order.payments.where.not(id: staff_payment.id).sole
      expect(remainder).to have_attributes(status: 'pending', response_code: 'PSPCHARGE0000002', amount: order.total - 10)
    end

    it 'keeps an authorised charge whose reference another payment carries' do
      adyen_session_payment(gateway: gateway, order: order, psp_reference: 'PSPCHARGE0000001', amount: 1)
      stub_request(:post, payments_url).
        to_return(adyen_json({ 'resultCode' => 'Authorised', 'pspReference' => 'PSPCHARGE0000001' }))

      result = Spree.payment_process_workflow.call(payment: staff_payment.reload, action: :authorize)

      expect(result).to be_success
      expect(staff_payment.reload).to have_attributes(status: 'pending', response_code: 'PSPCHARGE0000001')

      capture = stub_request(:post, "#{payments_url}/PSPCHARGE0000001/captures").
                to_return(adyen_json({ 'pspReference' => 'CAPTURE00000009', 'status' => 'received' }, status: 201))
      gateway.capture(Spree::Money.new(order.total, currency: order.currency), staff_payment.response_code)

      expect(capture).to have_been_requested.once
    end

    it 'makes no second charge for a payment Adyen already authorised' do
      staff_payment.update_columns(response_code: 'PSPCHARGE0000001')
      staff_payment.set_external_id('adyen', 'PSPCHARGE0000001')

      response = gateway.authorize(Spree::Money.new(order.total, currency: order.currency), card,
                                   payment_prefixed_id: staff_payment.prefixed_id)

      expect(response).to be_success
      expect(response.authorization).to eq('PSPCHARGE0000001')
      expect(a_request(:post, payments_url)).not_to have_been_made
    end
  end

  describe '#held_for_capture?' do
    it 'holds Klarna for Spree to capture unless Adyen captures it itself on this merchant account' do
      expect(gateway.held_for_capture?('klarna')).to be(true)

      gateway.preferred_held_methods_auto_captured = true

      expect(gateway.held_for_capture?('klarna')).to be(false)
    end

    it 'never holds a card or a method Adyen does not hold' do
      expect(gateway.held_for_capture?('visa')).to be(false)
      expect(gateway.held_for_capture?('ideal')).to be(false)
    end
  end

  describe '#can_void?' do
    it 'is false for a completed payment, which is refunded instead' do
      expect(gateway.can_void?(Spree::Payment.new(
                                 order: spree_orders(:placed),
                                 payment_method: spree_payment_methods(:credit_card),
                                 source: spree_credit_cards(:ready_to_ship),
                                 amount: 45.75,
                                 response_code: 'BGS-5',
                                 status: 'completed'
                               ))).to be(false)
      expect(gateway.can_void?(Spree::Payment.new(
                                 order: spree_orders(:other_placed),
                                 payment_method: spree_payment_methods(:credit_card),
                                 source: spree_credit_cards(:ready_to_ship),
                                 amount: 45.75,
                                 response_code: 'BGS-6',
                                 status: 'pending'
                               ))).to be(true)
    end
  end

  describe '#can_capture?' do
    it 'is false while Adyen has only received the payment' do
      awaiting = Spree::Payment.new(
        order: spree_orders(:placed),
        payment_method: spree_payment_methods(:credit_card),
        source: spree_credit_cards(:ready_to_ship),
        amount: 45.75,
        response_code: 'BGS-7',
        status: 'pending',
        metadata: { Spree::PaymentSessions::Adyen::AWAITING_AUTHORISATION => true }
      )

      expect(gateway.can_capture?(awaiting)).to be(false)
      expect(gateway.can_capture?(Spree::Payment.new(
                                    order: spree_orders(:other_placed),
                                    payment_method: spree_payment_methods(:credit_card),
                                    source: spree_credit_cards(:ready_to_ship),
                                    amount: 45.75,
                                    response_code: 'BGS-8',
                                    status: 'pending'
                                  ))).to be(true)
    end
  end

  describe '#gateway_dashboard_payment_url' do
    it "links to the payment's page in the test Customer Area" do
      expect(gateway.gateway_dashboard_payment_url(payment)).
        to eq('https://ca-test.adyen.com/ca/ca/accounts/showTx.shtml?pspReference=PSP0000000000001&txType=Payment')
    end

    it 'links to the live Customer Area outside test mode' do
      gateway.preferred_test_mode = false

      expect(gateway.gateway_dashboard_payment_url(payment)).to start_with('https://ca-live.adyen.com/')
    end

    it 'links a failed payment kept for an attempt refused at checkout by its response code' do
      refused = create_payment(
        order: spree_orders(:placed),
        payment_method: gateway,
        status: 'failed',
        response_code: 'PSPREFUSED000001',
        metadata: {}
      )

      expect(gateway.gateway_dashboard_payment_url(refused)).to include('pspReference=PSPREFUSED000001')
    end

    it 'is nil without a PSP reference' do
      payment.external_references.destroy_all

      expect(gateway.gateway_dashboard_payment_url(payment)).to be_nil
    end
  end

  describe '#credential_problem' do
    let(:merchants_url) { "#{AdyenHelpers::MANAGEMENT_URL}/merchants?pageSize=100" }
    let(:webhooks_url) { "#{AdyenHelpers::MANAGEMENT_URL}/merchants/#{gateway.preferred_merchant_account}/webhooks?pageSize=1" }

    it 'is nil when the credential reaches the merchant account with the webhook roles' do
      stub_request(:get, merchants_url).to_return(adyen_json({ 'data' => [{ 'id' => gateway.preferred_merchant_account }] }))
      stub_request(:get, webhooks_url).to_return(adyen_json({ 'data' => [] }))

      expect(gateway.credential_problem).to be_nil
    end

    it 'names a merchant account the credential cannot reach' do
      stub_request(:get, merchants_url).to_return(adyen_json({ 'data' => [{ 'id' => 'OtherECOM' }] }))

      expect(gateway.credential_problem).to include(gateway.preferred_merchant_account)
    end

    it 'names an invalid key' do
      stub_request(:get, merchants_url).to_return(adyen_json({ 'status' => 401 }, status: 401))

      expect(gateway.credential_problem).to include('rejected this API key')
    end

    it 'names a missing role' do
      stub_request(:get, merchants_url).to_return(adyen_json({ 'data' => [{ 'id' => gateway.preferred_merchant_account }] }))
      stub_request(:get, webhooks_url).to_return(adyen_json({ 'status' => 403 }, status: 403))

      expect(gateway.credential_problem).to include('Webhooks read and write')
    end
  end

  # Recorded against the test account by the author (Phase 15); never written
  # by a run. Each reads the ids it needs from the environment named in
  # spec/support/vcr.rb.
  describe 'against Adyen', :vcr do
    let(:psp_reference) { ENV.fetch('ADYEN_CAPTURE_PSP_REFERENCE', 'PSPAUTHORISED0001') }
    let(:payment) { adyen_session_payment(gateway: gateway, psp_reference: psp_reference, amount: BigDecimal('10')) }
    let(:captured) do
      adyen_session_payment(gateway: gateway, status: 'completed', amount: BigDecimal('10'),
                            psp_reference: ENV.fetch('ADYEN_CAPTURED_PSP_REFERENCE', 'PSPCAPTURED000001'))
    end

    # Every example's payment has the same id, and Adyen answers an
    # idempotency key it has seen with its first answer, so each example
    # moves the key on through the refusal count the key includes.
    def with_key(payment, action, count)
      payment.update_columns(metadata: payment.metadata.merge('adyen_refusals' => { action => count }))
      payment
    end

    it 'lists the configured merchant account', vcr: { cassette_name: 'merchants_reachable' } do
      expect(gateway.credential_problem).to be_nil
    end

    it 'names a merchant account the credential cannot reach', vcr: { cassette_name: 'merchants_unreachable' } do
      gateway.preferred_merchant_account = ENV.fetch('ADYEN_UNREACHABLE_MERCHANT_ACCOUNT', 'UnreachableECOM')

      expect(gateway.credential_problem).to include(gateway.preferred_merchant_account)
    end

    it 'names an invalid key', vcr: { cassette_name: 'credential_bad_key' } do
      gateway.preferred_api_key = 'AQE_invalid'

      expect(gateway.credential_problem).to include('rejected this API key')
    end

    it 'names a missing webhook role', vcr: { cassette_name: 'credential_missing_role' } do
      gateway.preferred_api_key = ENV.fetch('ADYEN_LIMITED_API_KEY', 'limited_api_key_test')

      expect(gateway.credential_problem).to include('Webhooks read and write')
    end

    it 'has a capture received', vcr: { cassette_name: 'capture_received' } do
      with_key(payment, 'capture', 1)
      response = gateway.capture(Spree::Money.new(BigDecimal('10'), currency: payment.currency), payment.response_code, {})

      expect(response).to be_requested
      expect(response.reference).to be_present
    end

    # Adyen accepts it and refuses it later, in its CAPTURE webhook.
    it 'has a capture of a captured payment received', vcr: { cassette_name: 'capture_captured_received' } do
      response = gateway.capture(Spree::Money.new(BigDecimal('10'), currency: captured.currency), captured.response_code, {})

      expect(response).to be_requested
    end

    it 'has a cancel received', vcr: { cassette_name: 'cancel_received' } do
      with_key(payment, 'cancel', 1)
      expect(gateway.void(payment.response_code, nil, {})).to be_requested
    end

    # Adyen accepts it and refuses it later, in its CANCELLATION webhook.
    it 'has a cancel of a captured payment received', vcr: { cassette_name: 'cancel_captured_received' } do
      expect(gateway.void(captured.response_code, nil, {})).to be_requested
    end

    it 'has a full refund received', vcr: { cassette_name: 'refund_received' } do
      response = gateway.credit(Spree::Money.new(BigDecimal('10'), currency: captured.currency), nil, captured.response_code, {})

      expect(response).to be_requested
      expect(response.authorization).to be_present
    end

    it 'has a partial refund received', vcr: { cassette_name: 'refund_partial_received' } do
      with_key(captured, 'refund', 1)
      expect(gateway.credit(Spree::Money.new(BigDecimal('4'), currency: captured.currency), nil, captured.response_code, {})).to be_requested
    end

    # Adyen accepts it and refuses it later, in its REFUND_FAILED webhook.
    it 'has a refund above the captured amount received', vcr: { cassette_name: 'refund_above_captured_received' } do
      with_key(captured, 'refund', 2)
      expect(gateway.credit(Spree::Money.new(BigDecimal('1000'), currency: captured.currency), nil, captured.response_code, {})).to be_requested
    end
  end
end

RSpec.describe SpreeAdyen::Gateway, 'configuration after save' do
  use_record_fixtures

  include ActiveJob::TestHelper

  let(:gateway) do
    SpreeAdyen::Gateway.create!(
      name: 'Adyen 6',
      preferences: { api_key: ENV.fetch('ADYEN_API_KEY', 'adyen_api_key_test'),
                     merchant_account: ENV.fetch('ADYEN_MERCHANT_ACCOUNT', 'SpreeTestECOM'),
                     test_mode: true }
    )
  end

  it 'is configured when created' do
    expect {
      SpreeAdyen::Gateway.create!(
        name: 'Adyen 7',
        preferences: { api_key: ENV.fetch('ADYEN_API_KEY', 'adyen_api_key_test'),
                       merchant_account: ENV.fetch('ADYEN_MERCHANT_ACCOUNT', 'SpreeTestECOM'), test_mode: true }
      )
    }.to have_enqueued_job(SpreeAdyen::ConfigureJob)
  end

  it 'is configured again when the credential or merchant account changes' do
    gateway

    expect { gateway.update!(preferred_api_key: 'AQE_new') }.to have_enqueued_job(SpreeAdyen::ConfigureJob).with(gateway.id)
    expect { gateway.update!(preferred_merchant_account: 'OtherECOM') }.to have_enqueued_job(SpreeAdyen::ConfigureJob)
    expect { gateway.update!(preferred_test_mode: false, preferred_live_url_prefix: '1797a841fbb37ca7-AdyenDemo') }.to have_enqueued_job(SpreeAdyen::ConfigureJob)
  end

  it 'is not configured again when only how Adyen captures held methods changes' do
    gateway

    expect { gateway.update!(preferred_held_methods_auto_captured: true) }.not_to have_enqueued_job(SpreeAdyen::ConfigureJob)
  end

  it 'is not configured again when only what configuration writes changes' do
    gateway

    expect do
      gateway.update!(preferred_client_key: 'test_KEY', preferred_hmac_key: 'AB' * 32, preferred_webhook_id: 'WBHK1')
    end.not_to have_enqueued_job(SpreeAdyen::ConfigureJob)
  end
end
