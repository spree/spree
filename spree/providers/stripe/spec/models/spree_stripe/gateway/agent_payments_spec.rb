require 'spec_helper'

# The recordings come from Stripe's test mode. To record again:
# RECORD_VCR=1 STRIPE_SECRET_KEY=… pnpm test:rspec stripe spec/models/spree_stripe/gateway/agent_payments_spec.rb
RSpec.describe SpreeStripe::Gateway::AgentPayments do
  use_record_fixtures

  let(:store) { @default_store }
  let(:secret_key) { ENV.fetch('STRIPE_SECRET_KEY', 'sk_test_1234567890') }
  # A fixed id, because the recorded intents carry it.
  let(:gateway) do
    SpreeStripe::Gateway.create!(id: 935_000_001, name: 'Stripe', store: store,
                                 preferences: { publishable_key: 'pk_test_1234567890', secret_key: secret_key })
  end
  let(:cart) { spree_carts(:filled) }

  let!(:profile_request) { stub_profile(status: 200, body: { id: 'profile_test_123', object: 'v2.network.business_profile' }) }
  let!(:account_request) { stub_account('US') }

  def stub_profile(status:, body:)
    stub_request(:get, 'https://api.stripe.com/v2/network/business_profiles/me').
      to_return(status: status, body: body.to_json, headers: { 'Content-Type' => 'application/json' })
  end

  def stub_account(country)
    stub_request(:get, 'https://api.stripe.com/v1/account').
      to_return(status: 200, body: { id: 'acct_123', object: 'account', country: country }.to_json)
  end

  def requirement(code)
    gateway.agent_payment_requirements.find { |requirement| requirement.code == code }
  end

  describe '#agent_payment_requirements' do
    it 'reads the merchant’s own profile and country, and links to what Stripe cannot answer' do
      expect(gateway.agent_payment_requirements.to_h { |requirement| [requirement.code, requirement.status] }).to eq(
        'stripe_profile' => 'met', 'stripe_country' => 'met', 'stripe_agents' => 'unknown', 'stripe_apple_pay' => 'optional'
      )
      expect(profile_request.with(headers: { 'Stripe-Version' => described_class::PROFILE_API_VERSION })).to have_been_requested
    end

    it 'asks for a profile when the account has none' do
      stub_profile(status: 404, body: { error: { code: 'not_found', message: 'Stripe business profile not found.' } })

      expect(requirement('stripe_profile')).to have_attributes(status: 'unmet', url: described_class::PROFILES_URL)
    end

    it 'names Stripe’s reason when it refuses the read' do
      stub_profile(status: 400, body: { error: { code: 'business_network_region_not_supported', message: 'Not in your region.' } })

      expect(requirement('stripe_profile')).to have_attributes(status: 'unmet', message: include('Not in your region.'))
    end

    it 'is unmet in a country where Stripe takes no agent payments' do
      stub_account('JP')

      expect(requirement('stripe_country')).to have_attributes(status: 'unmet', message: include('JP'))
    end

    it 'cannot tell the country when the key may not read the account' do
      stub_request(:get, 'https://api.stripe.com/v1/account').
        to_return(status: 403, body: { error: { type: 'invalid_request_error', message: 'No permission.' } }.to_json)

      expect(requirement('stripe_country').status).to eq('unknown')
    end
  end

  describe 'turning agent payments on' do
    it 'offers the handler with the profile read once, and never asks Stripe again to build it' do
      gateway.update!(agent_payments_enabled: true)
      handler = SpreeStripe::Gateway.find(gateway.id).offered_agent_payment_handlers.first

      expect(handler).to have_attributes(
        name: 'com.stripe.payments', id: "stripe_#{gateway.prefixed_id}", version: '2026-06-25',
        config: { environment: 'testmode', business_profile: 'profile_test_123' },
        instruments: [{ type: 'card' }, { type: 'link', config: { business_profile: 'profile_test_123' } }]
      )
      expect(profile_request).to have_been_requested.once
    end

    it 'is refused without a profile' do
      stub_profile(status: 404, body: { error: { code: 'not_found', message: 'Not found.' } })

      expect(gateway.update(agent_payments_enabled: true)).to be(false)
      expect(gateway.reload.offered_agent_payment_handlers).to eq([])
    end

    it 'declares Apple Pay once its merchant identifiers are set' do
      gateway.update!(agent_payments_enabled: true, preferred_apple_pay_merchant_identifiers: ['merchant.com.example', ' '])

      expect(gateway.offered_agent_payment_handlers.first.instruments.last).to eq(
        type: 'apple_pay', config: { apple_pay_merchant_identifiers: ['merchant.com.example'] }
      )
      expect(requirement('stripe_apple_pay').status).to eq('met')
    end

    it 'reads the profile again for another key, and offers nothing when it cannot' do
      gateway.update!(agent_payments_enabled: true)
      stub_profile(status: 200, body: { id: 'profile_456' })
      gateway.update!(preferred_secret_key: 'sk_live_another')

      expect(gateway.offered_agent_payment_handlers.first.config).to eq(environment: 'livemode', business_profile: 'profile_456')

      stub_profile(status: 500, body: { error: { message: 'Try later' } })
      gateway.update!(preferred_secret_key: 'sk_live_third')

      expect(gateway.reload.offered_agent_payment_handlers).to eq([])
    end
  end

  describe 'paying with an agent’s instrument' do
    before { gateway.update!(agent_payments_enabled: true, capture_method: 'checkout') }

    # A shared payment token, as an agent’s platform would be granted one.
    def shared_payment_token(payment_method = 'pm_card_visa', max_amount: 100_000)
      gateway.send(:preview_request, :post, '/v1/test_helpers/shared_payment/granted_tokens',
                   stripe_version: described_class::SHARED_PAYMENT_API_VERSION,
                   params: { payment_method: payment_method,
                             usage_limits: { currency: 'usd', max_amount: max_amount, expires_at: 1.hour.from_now.to_i } })[:id]
    end

    def instrument(token, type: 'card', credential_type: 'stripe_payment_token')
      { 'handler_id' => "stripe_#{gateway.prefixed_id}", 'type' => type, 'credential' => { 'type' => credential_type, 'token' => token } }
    end

    def pay(token, **options)
      gateway.create_payment_session(order: cart, external_data: { 'agent_instrument' => instrument(token, **options) })
    end

    def complete(session)
      gateway.complete_payment_session(payment_session: session)
      session.reload
    end

    it 'charges the shared payment token and settles the session', vcr: { cassette_name: 'agent_payment_charged' } do
      session = pay(shared_payment_token)

      expect(session).to be_processing
      expect(cart).to be_completion_claimed
      expect(session.external_data).to eq({})
      expect(complete(session)).to be_completed
      expect(session.payment).to be_completed
      expect(session.payment.amount).to eq(cart.total)
      expect(session.payment.source.customer).to be_nil
    end

    context 'with a cart holding several sellers’ goods' do
      let(:cart) do
        spree_carts(:ready_for_delivery).tap do |cart|
          Spree::LineItem.create!(cart: cart, variant: spree_variants(:shirt), quantity: 1, price: 10)
          spree_variants(:shirt).update!(seller: spree_sellers(:northwind))
          cart.reload.rebuild_fulfillments!
          cart.recalculate_totals!
        end
      end

      it 'pays for every seller’s order with one token, and refunds one of them', vcr: { cassette_name: 'agent_payment_several_sellers' } do
        payment = complete(pay(shared_payment_token)).payment
        group = Spree::Carts::Complete.call(cart: cart.reload).value

        expect(group).to be_a(Spree::OrderGroup)
        expect(group.orders.map(&:seller)).to contain_exactly(nil, spree_sellers(:northwind))
        expect(group.payments.sole).to eq(payment)
        expect(group.orders.sum(&:total)).to eq(payment.amount)
        expect(group.orders.map(&:payment_status)).to all(eq('paid'))

        seller_order = group.orders.find(&:seller)
        refund = Spree::Refunds::Create.call(payment: payment.reload, order: seller_order, amount: seller_order.total).value

        expect(refund.transaction_id).to start_with('re_')
        expect(payment.reload.credit_allowed).to eq(payment.amount - seller_order.total)
      end
    end

    it 'only authorizes when the merchant captures later', vcr: { cassette_name: 'agent_payment_authorized' } do
      gateway.update!(capture_method: 'manual')
      session = pay(shared_payment_token)

      expect(cart).to be_completion_claimed
      expect(complete(session)).to be_completed
      expect(session.payment).to be_pending
    end

    it 'answers a decline with a failed session', vcr: { cassette_name: 'agent_payment_declined' } do
      session = pay(shared_payment_token('pm_card_visa_chargeDeclined'))

      expect(session).to be_persisted.and be_failed
      expect(cart.payment_sessions.sole).to eq(session)

      retried = complete(pay(shared_payment_token))

      expect(retried).to be_completed
    end

    it 'leaves a payment the buyer has to act on pending', vcr: { cassette_name: 'agent_payment_requires_action' } do
      session = pay(shared_payment_token('pm_card_threeDSecure2Required'))

      expect(cart).not_to be_completion_claimed
      expect(complete(session)).to be_pending
      expect(session.payment).to be_nil
    end

    it 'saves no session for a token Stripe will not charge', vcr: { cassette_name: 'agent_payment_token_over_limit' } do
      session = pay(shared_payment_token(max_amount: 100))

      expect(session).not_to be_persisted
      expect(session.errors[:base].first).to include('greater than the remaining amount')
      expect(cart.reload.payment_sessions.sole).to be_canceled
    end

    it 'leaves a payment Stripe has not settled processing' do
      intent = Stripe::PaymentIntent.construct_from(id: 'pi_1', status: 'processing', metadata: { spree_agent_payment: gateway.prefixed_id })
      allow(Stripe::PaymentIntent).to receive_messages(create: intent, confirm: intent, retrieve: intent)

      session = pay('spt_123')

      expect(session).to be_processing
      expect(complete(session)).to be_processing
    end

    context 'when the answer to the charge is lost' do
      let(:intent) { Stripe::PaymentIntent.construct_from(id: 'pi_1', status: 'requires_payment_method', capture_method: 'manual', metadata: {}) }

      before do
        allow(Stripe::PaymentIntent).to receive(:create).and_return(intent)
        allow(Stripe::PaymentIntent).to receive(:confirm).and_raise(Stripe::APIConnectionError, 'Timed out')
      end

      it 'keeps the session, so the charge can still be found' do
        session = pay('spt_123')

        expect(session).to be_persisted.and be_processing
        expect(session.external_id).to eq('pi_1')
      end

      it 'holds the cart and asks Stripe later, in case the agent never does' do
        session = nil

        expect { session = pay('spt_123') }.to have_enqueued_job(SpreeStripe::SettleAgentPaymentJob)
        expect(cart).to be_completion_claimed
        expect(SpreeStripe::SettleAgentPaymentJob).to have_been_enqueued.with(session.id)
      end

      it 'holds no cart when the job that would free it cannot be queued' do
        allow(SpreeStripe::SettleAgentPaymentJob).to receive(:set).and_return(double(perform_later: false))

        expect { pay('spt_123') }.to raise_error(ActiveJob::EnqueueError)
        expect(cart).not_to be_completion_claimed
      end

      it 'frees the cart when the charge turns out to need the buyer' do
        allow(Stripe::PaymentIntent).to receive(:retrieve).and_return(
          Stripe::PaymentIntent.construct_from(id: 'pi_1', status: 'requires_action', capture_method: 'manual',
                                               metadata: { spree_agent_payment: gateway.prefixed_id })
        )

        expect(complete(pay('spt_123'))).to be_failed
        expect(cart).not_to be_completion_claimed
      end

      it 'is a provider failure, not a decline, when the charge never reached Stripe' do
        allow(Stripe::PaymentIntent).to receive(:retrieve).and_return(
          Stripe::PaymentIntent.construct_from(id: 'pi_1', status: 'requires_payment_method', capture_method: 'manual',
                                               metadata: { spree_agent_payment: gateway.prefixed_id })
        )
        session = complete(pay('spt_123'))

        expect(session).to be_failed
        expect(cart.payments.last.failure_kind).to eq('provider_error')
      end

      it 'does not ask for another payment when Stripe cannot say whether that charge stands' do
        pay('spt_123')
        allow(Stripe::PaymentIntent).to receive(:retrieve).and_raise(Stripe::APIConnectionError, 'timed out')

        expect { pay('spt_456') }.to raise_error(Spree::Core::PaymentInProgressError)
      end

      it 'never charges the buyer again while that charge stands' do
        pay('spt_123')
        allow(Stripe::PaymentIntent).to receive(:retrieve).
          and_return(Stripe::PaymentIntent.construct_from(id: 'pi_1', status: 'requires_capture', capture_method: 'manual', metadata: {}))

        expect { pay('spt_456') }.to raise_error(Spree::Core::PaymentInProgressError)
        expect(Stripe::PaymentIntent).to have_received(:confirm).once
      end
    end

    it 'repeats a charge whose request died under the same keys' do
      intent = Stripe::PaymentIntent.construct_from(id: 'pi_1', status: 'succeeded', metadata: {})
      keys = []
      allow(Stripe::PaymentIntent).to receive(:create) { |_payload, opts| keys << opts[:idempotency_key] and intent }
      allow(Stripe::PaymentIntent).to receive(:confirm) { |_id, _payload, opts| keys << opts[:idempotency_key] and intent }

      2.times do
        Spree::PaymentSession.transaction(requires_new: true) do
          pay('spt_123')
          raise ActiveRecord::Rollback
        end
      end

      expect(keys.first(2)).to eq(keys.last(2))
      expect(keys.uniq.size).to eq(2)
    end

    it 'raises when the key may not charge a token, rather than leaving a payment open' do
      intent = Stripe::PaymentIntent.construct_from(id: 'pi_1', status: 'requires_payment_method', metadata: {})
      allow(Stripe::PaymentIntent).to receive(:create).and_return(intent)
      allow(Stripe::PaymentIntent).to receive(:confirm).and_raise(Stripe::PermissionError, 'Not allowed')

      expect { pay('spt_123') }.to raise_error(Spree::Core::GatewayError, 'Not allowed')
    end

    it 'leaves the buyer’s open session alone when Stripe refuses the payment itself' do
      open_session = Spree::PaymentSessions::Stripe.create!(cart: cart, payment_method: gateway, amount: cart.total,
                                                            currency: cart.currency, external_id: 'pi_open')
      allow(Stripe::PaymentIntent).to receive(:retrieve).
        and_return(Stripe::PaymentIntent.construct_from(id: 'pi_open', status: 'requires_payment_method', metadata: {}))
      allow(Stripe::PaymentIntent).to receive(:cancel)
      allow(Stripe::PaymentIntent).to receive(:create).
        and_raise(Stripe::InvalidRequestError.new('Amount too small', 'amount', code: 'amount_too_small'))

      expect { pay('spt_123') }.to raise_error(Spree::Core::GatewayError, 'Amount too small')
      expect(Stripe::PaymentIntent).not_to have_received(:cancel)
      expect(open_session.reload).to be_pending
    end

    it 'refuses a credential it cannot charge before touching the buyer’s open session' do
      open_session = Spree::PaymentSessions::Stripe.create!(cart: cart, payment_method: gateway, amount: cart.total,
                                                            currency: cart.currency, external_id: 'pi_open')

      ['', nil, { 'nested' => 'token' }].each do |token|
        expect { pay(token) }.to raise_error(Spree::AgentPayments::InstrumentNotAccepted)
      end
      expect { pay('tok_123', credential_type: 'other') }.to raise_error(Spree::AgentPayments::InstrumentNotAccepted)
      expect { pay('{}', type: 'apple_pay', credential_type: 'pk_payment_token') }.to raise_error(Spree::AgentPayments::InstrumentNotAccepted)
      expect(open_session.reload).to be_pending
    end

    it 'takes an instrument only when a session is opened' do
      session = Spree::PaymentSessions::Stripe.create!(cart: cart, payment_method: gateway, amount: cart.total,
                                                       currency: cart.currency, external_id: 'pi_open')

      expect { gateway.update_payment_session(payment_session: session, external_data: { 'agent_instrument' => instrument('spt_123') }) }.
        to raise_error(Spree::AgentPayments::InstrumentNotAccepted)
    end

    context 'with Apple Pay' do
      before { gateway.update!(preferred_apple_pay_merchant_identifiers: ['merchant.com.example']) }

      # What Apple's simulator hands Stripe's iOS library, which Stripe turns
      # into a test card.
      it 'charges the token Stripe makes of it', vcr: { cassette_name: 'agent_payment_apple_pay' } do
        allow(gateway).to receive(:exchange_apple_pay_token).and_wrap_original do |exchange, *args|
          allow(Stripe::Token).to receive(:create).and_wrap_original do |create, payload, opts|
            create.call(payload.merge(pk_token: ''), opts)
          end
          exchange.call(*args)
        end
        token = { paymentData: { version: 'EC_v1' }, paymentMethod: { displayName: 'Simulated Instrument', network: 'Visa' },
                  transactionIdentifier: "ApplePayStubs~4242424242424242~200~USD~#{SecureRandom.uuid.upcase}" }.to_json

        session = complete(pay(token, type: 'apple_pay', credential_type: 'pk_payment_token'))

        expect(session).to be_completed
        expect(session.payment.source).to be_a(Spree::CreditCard)
      end

      it 'saves no session for a token Stripe cannot read', vcr: { cassette_name: 'agent_payment_apple_pay_unreadable' } do
        token = { paymentData: { version: 'EC_v1', data: 'AAAA' } }.to_json

        expect(pay(token, type: 'apple_pay', credential_type: 'pk_payment_token')).not_to be_persisted
      end

      it 'says a payment is in progress when the token it repeats has already paid' do
        Spree::PaymentSessions::Stripe.create!(cart: cart, payment_method: gateway, amount: cart.total,
                                               currency: cart.currency, external_id: 'pi_paid')
        allow(Stripe::PaymentIntent).to receive(:retrieve).
          and_return(Stripe::PaymentIntent.construct_from(id: 'pi_paid', status: 'succeeded', metadata: {}))
        allow(Stripe::Token).to receive(:create).and_raise(Stripe::InvalidRequestError.new('Token already used', 'pk_token'))

        expect { pay({ paymentData: { version: 'EC_v1' } }.to_json, type: 'apple_pay', credential_type: 'pk_payment_token') }.
          to raise_error(Spree::Core::PaymentInProgressError)
      end

      it 'answers a card refused while its token is read with Stripe’s reason' do
        allow(Stripe::Token).to receive(:create).and_raise(Stripe::CardError.new('Your card has expired.', 'exp_year', code: 'expired_card'))

        session = pay({ paymentData: { version: 'EC_v1' } }.to_json, type: 'apple_pay', credential_type: 'pk_payment_token')

        expect(session).not_to be_persisted
        expect(session.errors[:base]).to eq(['Your card has expired.'])
      end
    end
  end

  describe 'a webhook for a session that is not saved yet' do
    def stripe_now_says(status, amount_refunded: 0)
      allow(Stripe::PaymentIntent).to receive(:retrieve).and_return(
        Stripe::PaymentIntent.construct_from(id: 'pi_unknown', status: status, latest_charge: 'ch_1', metadata: {})
      )
      allow(Stripe::Charge).to receive(:retrieve).and_return(
        Stripe::Charge.construct_from(id: 'ch_1', refunded: amount_refunded == 5_000, amount_refunded: amount_refunded)
      )
    end

    before { stripe_now_says('succeeded') }

    def event_for(metadata, type: 'payment_intent.succeeded', amount: 5_000)
      allow(gateway).to receive(:verify_webhook_signature).and_return(
        Stripe::StripeObject.construct_from(
          type: type, data: { object: { id: 'pi_unknown', amount: amount, currency: 'usd', latest_charge: 'ch_1', metadata: metadata } }
        )
      )
      gateway.parse_webhook_event('{}', {})
    end

    # What Stripe was told of the cart when the charge was made.
    def agent_metadata(for_cart = cart)
      intent = Stripe::PaymentIntent.construct_from(id: 'pi_unknown', status: 'succeeded', metadata: {})
      sent = nil
      allow(Stripe::PaymentIntent).to receive(:create) { |payload, _opts| (sent = payload[:metadata]) && intent }
      gateway.send(:create_agent_payment_intent, 5_000, for_cart, 'key')
      sent
    end

    it 'records the charge, holding the cart it paid for' do
      event = event_for(agent_metadata)
      session = event[:payment_session]

      expect(event[:action]).to eq(:captured)
      expect(session).to be_persisted.and be_processing
      expect(session).to have_attributes(cart: cart, payment_method: gateway, external_id: 'pi_unknown', amount: 50, currency: 'USD')
      expect(cart).to be_completion_claimed
      expect(event_for(agent_metadata)[:payment_session]).to eq(session)
    end

    it 'places the order the shopper paid for, though the request that charged them died' do
      paid_cart = spree_carts(:ready_for_delivery)
      charged = SpreeStripe::Units.to_stripe(paid_cart.total, paid_cart.currency)
      metadata = agent_metadata(paid_cart)
      event = event_for(metadata, amount: charged)
      allow(Stripe::PaymentIntent).to receive(:retrieve).and_return(
        Stripe::PaymentIntent.construct_from(id: 'pi_unknown', status: 'succeeded', latest_charge: nil, metadata: metadata)
      )

      Spree::Payments::HandleWebhookJob.new.perform(payment_method_id: gateway.id, action: event[:action],
                                                    payment_session_id: event[:payment_session].id, metadata: event[:metadata])

      expect(paid_cart.reload.order).to be_completed
      expect(paid_cart.order.payments.valid.sole).to have_attributes(response_code: 'pi_unknown', status: 'completed')
    end

    it 'returns the money when another buyer holds the cart by now' do
      paid_cart = spree_carts(:ready_for_delivery)
      charged = SpreeStripe::Units.to_stripe(paid_cart.total, paid_cart.currency)
      metadata = agent_metadata(paid_cart)
      paid_cart.rotate_token!
      event = event_for(metadata, amount: charged)
      allow(Stripe::PaymentIntent).to receive(:retrieve).and_return(
        Stripe::PaymentIntent.construct_from(id: 'pi_unknown', status: 'succeeded', latest_charge: nil, metadata: metadata)
      )
      allow(Stripe::Refund).to receive(:create).and_return(Stripe::Refund.construct_from(id: 're_1', status: 'succeeded'))

      Spree::Payments::HandleWebhookJob.new.perform(payment_method_id: gateway.id, action: event[:action],
                                                    payment_session_id: event[:payment_session].id, metadata: event[:metadata])

      expect(Stripe::Refund).to have_received(:create).once
      expect(paid_cart.reload.order).to be_nil
      expect(paid_cart).not_to be_completion_claimed
    end

    it 'records nothing for a charge released or refunded before its event arrived' do
      metadata = agent_metadata

      stripe_now_says('canceled')
      expect { expect(event_for(metadata, type: 'payment_intent.amount_capturable_updated')).to be_nil }.not_to change(Spree::PaymentSession, :count)
      stripe_now_says('succeeded', amount_refunded: 5_000)
      expect { expect(event_for(metadata)).to be_nil }.not_to change(Spree::PaymentSession, :count)
    end

    it 'leaves a charge partly refunded before its event arrived to staff' do
      metadata = agent_metadata
      stripe_now_says('succeeded', amount_refunded: 1_000)
      allow(Rails.error).to receive(:report)

      expect { expect(event_for(metadata)).to be_nil }.not_to change(Spree::PaymentSession, :count)
      expect(Rails.error).to have_received(:report).
        with(Spree::Core::GatewayError, hash_including(context: hash_including(payment_intent_id: 'pi_unknown')))
    end

    it 'asks Stripe to send the charge again when Stripe cannot be asked about it' do
      metadata = agent_metadata
      allow(Stripe::PaymentIntent).to receive(:retrieve).and_raise(Stripe::APIConnectionError, 'timed out')

      expect { event_for(metadata) }.to raise_error(Spree::PaymentMethod::WebhookSessionPendingError)
    end

    it 'records it on the order when the cart was placed with another payment meanwhile' do
      metadata = agent_metadata
      order = spree_orders(:placed)
      order.update_columns(cart_id: cart.id)

      expect(event_for(metadata)[:payment_session]).to have_attributes(order: order, cart: nil)
    end

    it 'leaves a payment whose cart another installation signed alone, and reports it' do
      metadata = agent_metadata.merge('spree_cart' => cart.to_signed_global_id(for: 'something_else', expires_in: nil).to_s)

      allow(Rails.error).to receive(:report)

      expect { expect(event_for(metadata)).to be_nil }.not_to change(Spree::PaymentSession, :count)
      expect(Rails.error).to have_received(:report).
        with(ActiveSupport::MessageVerifier::InvalidSignature, hash_including(context: hash_including(payment_intent_id: 'pi_unknown')))
    end

    it 'reports a charge whose cart is gone' do
      metadata = agent_metadata
      allow(Rails.error).to receive(:report)
      Spree::Cart.where(id: cart.id).update_all(id: 999_999_999)

      expect(event_for(metadata)).to be_nil
      expect(Rails.error).to have_received(:report).with(ActiveRecord::RecordNotFound, hash_including(handled: false))
    end

    it 'asks Stripe to send the charge again when the database gives up on the cart' do
      metadata = agent_metadata

      [ActiveRecord::LockWaitTimeout, ActiveRecord::QueryCanceled, ActiveRecord::ConnectionNotEstablished].each do |error|
        allow_any_instance_of(Spree::Cart).to receive(:with_lock).and_raise(error)
        expect { event_for(metadata) }.to raise_error(Spree::PaymentMethod::WebhookSessionPendingError)
      end
    end

    it 'asks Stripe to send a decline again' do
      expect { event_for(agent_metadata, type: 'payment_intent.payment_failed') }.
        to raise_error(Spree::PaymentMethod::WebhookSessionPendingError)
    end

    it 'ignores any other payment on the account' do
      expect(event_for({ spree_agent_payment: 'pm_other' })).to be_nil
      expect(event_for({})).to be_nil
    end
  end

  describe '#test_agent_payment' do
    it 'authorizes a small amount and releases it, creating no order', vcr: { cassette_name: 'agent_payment_test_payment' } do
      expect { expect(gateway.test_agent_payment.status).to eq('succeeded') }.not_to change(Spree::Order, :count)
      expect(WebMock).to have_requested(:post, %r{payment_intents/pi_\w+/cancel})
    end

    it 'is not offered with live keys' do
      gateway.preferred_secret_key = 'sk_live_123'

      expect(gateway.test_agent_payment).to be_unsupported
    end
  end
end
