require 'spec_helper'

RSpec.describe SpreeAdyen::Gateway, 'payment sessions' do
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
  let(:return_url) { 'https://shop.example.com/checkout/return' }
  let(:sessions_url) { "#{AdyenHelpers::CHECKOUT_URL}/sessions" }

  before do
    Spree::AllowedOrigin.create!(store: store, origin: 'https://shop.example.com')
    allow_any_instance_of(described_class).to receive(:wait_before_retry)
  end

  def stub_session_create(id: 'CSAAAA1111BBBB22', session_data: 'Ab02b4c0!CREATED')
    stub_request(:post, sessions_url).
      to_return(adyen_json({ 'id' => id, 'sessionData' => session_data, 'expiresAt' => 1.hour.from_now.iso8601 }, status: 201))
  end

  def create_session(external_data = { 'return_url' => return_url })
    gateway.create_payment_session(order: order, external_data: external_data)
  end

  def existing_session(owner = { order: order }, **attributes)
    Spree::PaymentSessions::Adyen.create!(
      **owner,
      payment_method: gateway,
      amount: order.total,
      currency: order.currency,
      external_id: 'CSEXISTING000001',
      external_data: { 'session_data' => 'Ab02b4c0!SESSIONDATA', 'manual_capture' => false, 'payable' => false },
      **attributes
    )
  end

  describe '#create_payment_session' do
    it 'creates an unpayable session and stores what the storefront and the gem need' do
      stub = stub_session_create
      session = create_session('return_url' => return_url, 'channel' => 'iOS', 'session_data' => 'forged', 'payable' => true)

      expect(stub.with(body: hash_including('payable' => false, 'returnUrl' => return_url, 'channel' => 'iOS'))).to have_been_requested
      expect(session).to have_attributes(external_id: 'CSAAAA1111BBBB22', status: 'pending', amount: order.total_minus_store_credits)
      expect(session.external_data).to include(
        'session_data' => 'Ab02b4c0!CREATED', 'client_key' => 'test_CLIENTKEY', 'environment' => 'test', 'channel' => 'iOS',
        'return_url' => return_url, 'reference' => "#{order.prefixed_id}-1", 'payable' => false
      )
    end

    it "leaves the shopper reference out when the customer's profile is not to be attached" do
      order.update!(customer: spree_customers(:jane))
      stub_session_create

      create_session
      expect(a_request(:post, sessions_url).with(body: hash_including('shopperReference' => "customer_#{order.customer_id}"))).to have_been_made

      stub_session_create(id: 'CSSECOND00000002')
      session = gateway.create_payment_session(order: order, external_data: { 'return_url' => return_url }, attach_customer_profile: false)
      expect(session).not_to be_customer_profile_attached
      expect(a_request(:post, sessions_url).with { |request| request.body.exclude?('shopperReference') }).to have_been_made
    end

    it 'keys the request on the cart, its session count and what it asks for' do
      stub_session_create
      create_session
      key = ->(request) { request.headers['Idempotency-Key'] }
      first_key = nil
      expect(a_request(:post, sessions_url).with { |request| first_key = key.call(request) }).to have_been_made
      expect(first_key).to match(/\Aspree-#{order.prefixed_id}-1-session-\h{12}\z/)
      expect(first_key.length).to be < 64
    end

    it 'gets a new key for a corrected request after Adyen refused one' do
      keys = []
      stub_request(:post, sessions_url).
        with { |request| keys << request.headers['Idempotency-Key'] }.
        to_return(adyen_json({ 'errorCode' => '702', 'message' => 'Invalid field' }, status: 422)).then.
        to_return(adyen_json({ 'id' => 'CSRETRY000000001', 'sessionData' => 'x' }, status: 201))

      expect { create_session }.to raise_error(Spree::Core::GatewayError)
      create_session('return_url' => return_url, 'channel' => 'Android')

      expect(keys.uniq.size).to eq(2)
    end

    it 'refuses a zero amount' do
      expect { gateway.create_payment_session(order: order, amount: 0, external_data: { 'return_url' => return_url }) }.
        to raise_error(Spree::Core::GatewayError, /greater than zero/)
    end

    it 'refuses a return URL missing or outside the allowed origins' do
      expect { create_session({}) }.to raise_error(Spree::Core::GatewayError, /allowed origins/)
      expect { create_session('return_url' => 'https://evil.example.com/steal') }.to raise_error(Spree::Core::GatewayError, /allowed origins/)
    end

    it 'cancels the open sessions of the cart locally' do
      stub_session_create(id: 'CSFIRST000000001')
      first = create_session
      stub_session_create(id: 'CSSECOND00000002')

      create_session

      expect(first.reload).to be_canceled
      expect(a_request(:patch, %r{/sessions/})).not_to have_been_made
    end

    it 'leaves the open session as it was when Adyen refuses the new one' do
      stub_session_create(id: 'CSFIRST000000001')
      first = create_session
      stub_request(:post, sessions_url).
        to_return(adyen_json({ 'errorCode' => '702', 'message' => 'Invalid field' }, status: 422))

      expect { create_session('return_url' => return_url, 'channel' => 'Android') }.to raise_error(Spree::Core::GatewayError)

      expect(first.reload.status).to eq('pending')
    end

    it 'refuses a cart with a completed Adyen session' do
      stub_session_create
      create_session.update_column(:status, 'completed')

      expect { create_session }.to raise_error(Spree::Core::PaymentInProgressError, /already been paid/)
    end
  end

  describe '#update_payment_session' do
    let(:session) { existing_session }

    it "changes Spree's amount only while the session is not payable, merging other data" do
      gateway.update_payment_session(payment_session: session, amount: '1.00', external_data: { 'note' => 'x', 'payable' => true })

      expect(session.reload.amount).to eq(1)
      expect(session.external_data).to include('note' => 'x', 'payable' => false)
      expect(a_request(:any, /adyen/)).not_to have_been_made
    end

    it 'refuses a new amount once the session is payable' do
      session.update!(external_data: session.external_data.merge('payable' => true))

      expect { gateway.update_payment_session(payment_session: session, amount: '1.00') }.
        to raise_error(Spree::Core::GatewayError, /Create a new payment session/)
    end

    describe 'submit' do
      let(:update_url) { "#{AdyenHelpers::CHECKOUT_URL}/sessions/#{session.external_id}" }

      it 'makes the session payable at the amount Spree holds' do
        minor_units = SpreeAdyen::Amounts.to_adyen(session.amount, session.currency)
        stub = stub_request(:patch, update_url).
               with(body: hash_including('sessionData' => 'Ab02b4c0!SESSIONDATA', 'payable' => true,
                                         'amount' => { 'value' => minor_units, 'currency' => session.currency })).
               to_return(adyen_json({ 'id' => session.external_id, 'sessionData' => 'Ab02b4c0!PAYABLE' }))

        gateway.update_payment_session(payment_session: session, amount: '999.00', external_data: { 'submit' => true })

        expect(stub).to have_been_requested
        expect(session.reload).to be_payable
        expect(session.session_data).to eq('Ab02b4c0!PAYABLE')
        expect(session.amount).not_to eq(999)
      end

      it 'answers a payable session from what is stored' do
        session.update!(external_data: session.external_data.merge('payable' => true))

        expect(gateway.update_payment_session(payment_session: session, external_data: { 'submit' => true })).to eq(session)
        expect(a_request(:patch, update_url)).not_to have_been_made
      end

      it 'refuses a session whose amount is not what the cart owes, before Adyen hears of it' do
        session.update_columns(amount: session.amount - 1)

        expect { gateway.update_payment_session(payment_session: session, external_data: { 'submit' => true }) }.
          to raise_error(Spree::Core::GatewayError, /amount due has changed/)
        expect(a_request(:patch, update_url)).not_to have_been_made
      end

      it 'refuses a payable session once the cart owes another amount' do
        session.update!(external_data: session.external_data.merge('payable' => true))
        order.update_columns(total: order.total + 5)

        expect { gateway.update_payment_session(payment_session: session.reload, external_data: { 'submit' => true }) }.
          to raise_error(Spree::Core::GatewayError, /amount due has changed/)
      end

      # SANDBOX-V2-2Q: Adyen took the money for a cart with no email, then
      # the order could not be placed.
      context 'when the session pays a cart' do
        let(:cart) { spree_carts(:ready_for_delivery) }
        let(:session) { existing_session({ cart: cart }, amount: cart.amount_due) }

        it 'refuses while the cart could not be placed once paid, before Adyen hears of it' do
          cart.update_column(:email, nil)

          expect { gateway.update_payment_session(payment_session: session, external_data: { 'submit' => true }) }.
            to raise_error(Spree::Core::GatewayError, I18n.t('spree.checkout_requirements.email_required'))
          expect(a_request(:patch, update_url)).not_to have_been_made
          expect(session.reload).not_to be_payable
        end

        it 'refuses on a check only completion makes, such as stock' do
          cart.line_items.each { |item| item.variant.stock_levels.update_all(count_on_hand: 0, backorderable: false) }

          expect { gateway.update_payment_session(payment_session: session, external_data: { 'submit' => true }) }.
            to raise_error(Spree::Core::GatewayError, I18n.t('spree.cart_line_item.out_of_stock', li_name: cart.line_items.first.name))
          expect(a_request(:patch, update_url)).not_to have_been_made
        end

        it 'makes the session payable once the cart can be placed' do
          stub_request(:patch, update_url).to_return(adyen_json({ 'id' => session.external_id, 'sessionData' => 'Ab02b4c0!PAYABLE' }))

          gateway.update_payment_session(payment_session: session, external_data: { 'submit' => true })

          expect(session.reload).to be_payable
        end
      end

      it 'refuses a session that is not pending' do
        session.cancel

        expect { gateway.update_payment_session(payment_session: session, external_data: { 'submit' => true }) }.
          to raise_error(Spree::Core::GatewayError, /can no longer be paid/)
      end

      it "raises Adyen's refusal of a repeated update" do
        stub_request(:patch, update_url).to_return(adyen_json({ 'errorCode' => '14_030', 'message' => 'Session is already payable' }, status: 422))

        expect { gateway.update_payment_session(payment_session: session, external_data: { 'submit' => true }) }.
          to raise_error(Spree::Core::GatewayError, /already payable/)
      end
    end
  end

  describe '#complete_payment_session' do
    let(:session) do
      existing_session(external_data: { 'session_data' => 'x', 'reference' => "#{order.prefixed_id}-1",
                                        'manual_capture' => false, 'payable' => true })
    end
    let(:minor_units) { SpreeAdyen::Amounts.to_adyen(order.total, order.currency) }
    let(:result_url) { "#{AdyenHelpers::CHECKOUT_URL}/sessions/#{session.external_id}?sessionResult=RESULT" }
    let(:details_url) { "#{AdyenHelpers::CHECKOUT_URL}/payments/details" }

    def session_result(status:, result_code: 'Authorised', payments: 1, value: minor_units, variant: { 'type' => 'scheme', 'brand' => 'visa' })
      {
        'id' => session.external_id, 'status' => status, 'reference' => "#{order.prefixed_id}-1",
        'payments' => Array.new(payments) do |index|
          { 'pspReference' => "PSP000000000000#{index}", 'resultCode' => result_code, 'paymentMethod' => variant,
            'amount' => { 'value' => value, 'currency' => order.currency },
            'additionalData' => { 'cardSummary' => '1111', 'expiryDate' => '03/2030' } }
        end
      }
    end

    def complete(params = { 'session_result' => 'RESULT' })
      gateway.complete_payment_session(payment_session: session, params: params)
    end

    it 'settles a completed session as captured and completes it' do
      stub_request(:get, result_url).to_return(adyen_json(session_result(status: 'completed')))

      complete

      payment = session.reload.payment
      expect(session).to be_completed
      expect(payment).to be_completed
      expect(payment.external_id_for('adyen')).to eq('PSP0000000000000')
      expect(payment.metadata).to include('adyen_variant' => 'visa')
      expect(payment.capture_events.sole.transaction_id).to eq('PSP0000000000000')
      expect(payment.source).to be_a(SpreeAdyen::PaymentSources::Card)
    end

    it 'settles as authorized when the session asked Adyen to hold the money' do
      session.update!(external_data: session.external_data.merge('manual_capture' => true))
      stub_request(:get, result_url).to_return(adyen_json(session_result(status: 'completed')))

      complete

      expect(session.reload.payment).to be_pending
    end

    it 'settles as captured a method Adyen captures at once, whatever the session asked' do
      session.update!(external_data: session.external_data.merge('manual_capture' => true))
      stub_request(:get, result_url).to_return(adyen_json(session_result(status: 'completed', variant: { 'type' => 'ideal' })))

      complete

      expect(session.reload.payment).to be_completed
      expect(session.payment.source).to be_a(SpreeAdyen::PaymentSources::Ideal)
    end

    it 'settles as authorized a method Adyen holds for a capture request, though the store captures at checkout' do
      stub_request(:get, result_url).to_return(adyen_json(session_result(status: 'completed', variant: { 'type' => 'klarna' })))

      complete

      expect(session.reload.payment).to be_pending
      expect(session.payment.capture_events).to be_empty
    end

    it 'settles as captured a held method Adyen captures itself on this merchant account' do
      gateway.update!(preferred_held_methods_auto_captured: true)
      stub_request(:get, result_url).to_return(adyen_json(session_result(status: 'completed', variant: { 'type' => 'klarna' })))

      complete

      expect(session.reload.payment).to be_completed
    end

    it 'settles a pending payment as authorized, though Adyen reports no amount for it' do
      body = session_result(status: 'paymentPending')
      body['payments'] = [{ 'resultCode' => 'Received', 'pspReference' => 'PSP0000000000000' }]
      stub_request(:get, result_url).to_return(adyen_json(body))

      complete

      expect(session.reload).to be_completed
      expect(session.payment).to be_pending
    end

    # Adyen holds money Spree did not ask for, so it is recorded to be returned.
    it 'records a pending payment of the wrong amount as one Spree does not keep' do
      allow(Rails.error).to receive(:report)
      stub_request(:get, result_url).
        to_return(adyen_json(session_result(status: 'paymentPending', result_code: 'Received', value: minor_units + 1)))

      complete

      expect(session.reload.payment).to be_unapplied
      expect(Rails.error).to have_received(:report).with(an_instance_of(Spree::PaymentSession::SettlementMismatch), anything)
    end

    it 'fails a session Adyen refused' do
      stub_request(:get, result_url).to_return(adyen_json(session_result(status: 'refused', result_code: 'Refused')))

      complete

      expect(session.reload).to be_failed
      expect(session.payment).to be_nil
    end

    it 'fails a session Adyen closed after refused attempts, leaving the attempts to their refusal webhooks' do
      stub_request(:get, result_url).to_return(adyen_json(session_result(status: 'refused', result_code: 'Refused', payments: 0)))

      complete

      expect(session.reload).to be_failed
      expect(order.payments.failed).to be_empty
    end

    it 'records a refusal with no reason code as declined' do
      stub_request(:get, result_url).to_return(adyen_json(session_result(status: 'refused', result_code: 'Refused')))

      complete

      expect(order.payments.failed.sole.failure_kind).to eq('declined')
    end

    it 'records a refusal for an expired card as an expired card' do
      body = session_result(status: 'refused', result_code: 'Refused')
      body['payments'].first.merge!('refusalReason' => 'Expired Card', 'refusalReasonCode' => '6')
      stub_request(:get, result_url).to_return(adyen_json(body))

      complete

      failed = order.payments.failed.sole
      expect(failed.failure_kind).to eq('expired_card')
      expect(failed.metadata['gateway_processing_errors']).to eq([{ 'message' => 'Expired Card', 'code' => '6' }])
      # Its refusal webhook names the same attempt, so it is not kept twice.
      expect(failed.response_code).to eq('PSP0000000000000')
    end

    it 'expires an expired session' do
      stub_request(:get, result_url).to_return(adyen_json(session_result(status: 'expired', payments: 0)))

      complete

      expect(session.reload.status).to eq('expired')
    end

    it "raises Adyen's reason for a session still active, leaving it open" do
      stub_request(:get, result_url).to_return(adyen_json(session_result(status: 'active', payments: 0)))

      expect { complete }.to raise_error(Spree::Core::GatewayError, /Adyen did not accept the payment/)
      expect(session.reload).to be_pending
    end

    it 'records a payment of the wrong amount at what Adyen took, as one Spree does not keep' do
      allow(Rails.error).to receive(:report)
      stub_request(:get, result_url).to_return(adyen_json(session_result(status: 'completed', value: minor_units + 1)))

      complete

      payment = session.reload.payment
      expect(payment).to be_unapplied
      expect(payment.amount).to eq(SpreeAdyen::Amounts.from_adyen(minor_units + 1, order.currency))
    end

    it 'settles nothing for two payments' do
      stub_request(:get, result_url).to_return(adyen_json(session_result(status: 'completed', payments: 2)))

      expect { complete }.to raise_error(Spree::Core::GatewayError, /2 payments/)
      expect(session.reload.payment).to be_nil
    end

    it 'settles a redirect that names this session' do
      stub_request(:post, details_url).with(body: hash_including('details' => { 'redirectResult' => 'REDIRECT' })).
        to_return(adyen_json({ 'pspReference' => 'PSPREDIRECT00001', 'resultCode' => 'Authorised', 'merchantReference' => "#{order.prefixed_id}-1",
                               'amount' => { 'value' => minor_units, 'currency' => order.currency }, 'paymentMethod' => { 'type' => 'ideal' } }))

      complete('external_data' => { 'redirect_result' => 'REDIRECT' })

      expect(session.reload).to be_completed
    end

    it 'settles nothing for a redirect of another session' do
      stub_request(:post, details_url).
        to_return(adyen_json({ 'pspReference' => 'PSPREDIRECT00002', 'resultCode' => 'Authorised', 'merchantReference' => 'cart_other-1',
                               'amount' => { 'value' => minor_units, 'currency' => order.currency }, 'paymentMethod' => { 'type' => 'ideal' } }))

      expect { complete('external_data' => { 'redirect_result' => 'REDIRECT' }) }.to raise_error(Spree::Core::GatewayError, /another session/)
      expect(session.reload.payment).to be_nil
    end

    it 'settles a session Spree canceled after it was made payable, which stays canceled' do
      session.cancel
      stub_request(:get, result_url).to_return(adyen_json(session_result(status: 'completed')))

      complete

      expect(session.reload).to be_canceled
      expect(session.payment).to be_completed
    end

    it 'requires a session or redirect result' do
      expect { complete({}) }.to raise_error(Spree::Core::GatewayError, /required/)
    end

    describe 'the source a payment gets' do
      it 'saves a card the buyer asked to keep' do
        result = session_result(status: 'completed')
        result['payments'][0]['additionalData']['tokenization.storedPaymentMethodId'] = 'STORED00000001'
        stub_request(:get, result_url).to_return(adyen_json(result))

        complete

        card = session.reload.payment.source
        expect(card).to be_a(Spree::CreditCard)
        expect(card).to have_attributes(gateway_payment_profile_id: 'STORED00000001', gateway_customer_profile_id: "customer_#{order.customer.id}",
                                        cc_type: 'visa', last_digits: '1111', customer: order.customer)
      end

      it "never adopts another customer's card with the same token" do
        others = create_credit_card(
          payment_method: gateway,
          customer: spree_customers(:jane),
          gateway_payment_profile_id: 'STORED00000003'
        )
        result = session_result(status: 'completed')
        result['payments'][0]['additionalData']['tokenization.storedPaymentMethodId'] = 'STORED00000003'
        stub_request(:get, result_url).to_return(adyen_json(result))

        complete

        card = session.reload.payment.source
        expect(card).not_to eq(others)
        expect(card).to have_attributes(customer: order.customer, last_digits: '1111')
      end

      it 'records a wallet on the saved card' do
        result = session_result(status: 'completed', variant: { 'type' => 'applepay', 'brand' => 'mc' })
        result['payments'][0]['additionalData']['tokenization.storedPaymentMethodId'] = 'STORED00000002'
        stub_request(:get, result_url).to_return(adyen_json(result))

        complete

        expect(session.reload.payment.source).to have_attributes(cc_type: 'master', wallet: { 'type' => 'apple_pay' })
      end
    end
  end

  describe '#cancel_payment_session' do
    it 'cancels locally, with no Adyen call' do
      session = existing_session

      expect(gateway.cancel_payment_session(payment_session: session)).to be(true)
      expect(session.reload).to be_canceled
      expect(a_request(:any, /adyen/)).not_to have_been_made
    end
  end

  # Recorded against the test account by the author (Phase 15).
  describe 'against Adyen', :vcr do
    let(:customer) { spree_customers(:jane) }
    let(:order) { spree_orders(:other_draft).tap { |order| order.update!(customer: customer) } }

    it 'creates a session for a signed-in customer', vcr: { cassette_name: 'session_create' } do
      expect(create_session.external_data['session_data']).to be_present
    end

    it 'creates a manual-capture session', vcr: { cassette_name: 'session_create_manual_capture' } do
      allow(gateway).to receive(:capture_at_checkout?).and_return(false)

      expect(create_session.manual_capture?).to be(true)
    end

    it 'creates an iOS session', vcr: { cassette_name: 'session_create_ios' } do
      expect(create_session('return_url' => return_url, 'channel' => 'iOS').external_data['channel']).to eq('iOS')
    end

    it "creates a guest's session", vcr: { cassette_name: 'session_create_guest' } do
      order.update_columns(customer_id: nil)

      expect(gateway.create_payment_session(order: order.reload, external_data: { 'return_url' => return_url })).to be_persisted
    end

    it 'makes a session payable', vcr: { cassette_name: 'session_submit' } do
      session = create_session

      gateway.update_payment_session(payment_session: session, external_data: { 'submit' => true })

      expect(session.reload).to be_payable
    end

    it 'has a repeated submit refused', vcr: { cassette_name: 'session_submit_already_payable' } do
      # The amount of the session the recording made payable.
      order.update_columns(total: BigDecimal('124.99'))
      session = existing_session(amount: BigDecimal('124.99'),
                                 external_id: ENV.fetch('ADYEN_PAYABLE_SESSION_ID', 'CSPAYABLE0000001'),
                                 external_data: { 'session_data' => ENV.fetch('ADYEN_PAYABLE_SESSION_DATA', 'Ab02b4c0!PAYABLE') })

      expect { gateway.update_payment_session(payment_session: session, external_data: { 'submit' => true }) }.
        to raise_error(Spree::Core::GatewayError)
    end

    # The amount each recorded session was paid for, which settlement checks.
    {
      'session_result_completed' => %w[PAID completed 884.99],
      'session_result_saved_card' => %w[SAVED_CARD completed 884.99]
    }.each do |cassette, (env, status, recorded_amount)|
      it "reads #{cassette.delete_prefix('session_result_')}", vcr: { cassette_name: cassette } do
        order.update_columns(total: BigDecimal(recorded_amount)) if recorded_amount
        session = existing_session(external_id: ENV.fetch("ADYEN_#{env}_SESSION_ID", "CS#{env}0000001"),
                                   amount: BigDecimal(recorded_amount || order.total.to_s),
                                   external_data: { 'reference' => "#{order.prefixed_id}-1", 'payable' => true })

        gateway.complete_payment_session(payment_session: session, params: { 'session_result' => ENV.fetch("ADYEN_#{env}_SESSION_RESULT", 'RESULT') })

        expect(session.reload.status).to eq(status)
      end
    end

    it 'reads an authorised redirect', vcr: { cassette_name: 'payment_details_authorised' } do
      session = existing_session( # The Alipay payment the redirect result was recorded from.
        amount: BigDecimal('94.99'),
        external_data: { 'reference' => 'cart_p6klVeMgbn-3' }
      )

      gateway.complete_payment_session(payment_session: session,
                                       params: { 'external_data' => { 'redirect_result' => ENV.fetch('ADYEN_AUTHORISED_REDIRECT_RESULT',
                                                                                                     'REDIRECT') } })

      expect(session.reload).to be_completed
    end

    it 'reads a refused redirect', vcr: { cassette_name: 'payment_details_refused' } do
      session = existing_session

      expect do
        gateway.complete_payment_session(payment_session: session,
                                         params: { 'external_data' => { 'redirect_result' => ENV.fetch('ADYEN_REFUSED_REDIRECT_RESULT',
                                                                                                       'REDIRECT') } })
      end.to raise_error(Spree::Core::GatewayError, /Adyen did not accept the payment/)
    end
  end
end
