require 'spec_helper'

RSpec.describe SpreeStripe::Gateway do
  use_record_fixtures

  let(:store) { @default_store }
  let(:gateway) do
    SpreeStripe::Gateway.create!(
      name: 'Stripe 1',
      preferences: { publishable_key: ENV.fetch('STRIPE_PUBLISHABLE_KEY', 'pk_test_1234567890'),
                     secret_key: ENV.fetch('STRIPE_SECRET_KEY', 'sk_test_1234567890') },
      store: store
    )
  end
  let(:amount) { 100 }

  it 'says it can charge a saved card with no shopper present' do
    expect(gateway.unattended_payments_supported?).to be(true)
  end

  it 'records a declined session as its webhook arrives, since a retry can still pay it' do
    expect(gateway.delay_session_failure_webhooks?).to be(false)
  end

  describe '#can_void?' do
    it 'is false for a completed payment, which Stripe cannot cancel' do
      expect(gateway.can_void?(Spree::Payment.new(status: 'completed'))).to be false
    end

    it 'is true for an authorized payment' do
      expect(gateway.can_void?(Spree::Payment.new(status: 'pending'))).to be true
    end
  end

  describe '#cancel_voids?' do
    it 'is false for a completed payment, which is refunded or kept rather than voided' do
      expect(gateway.cancel_voids?(Spree::Payment.new(status: 'completed'))).to be false
    end

    it 'is true for an authorized payment' do
      expect(gateway.cancel_voids?(Spree::Payment.new(status: 'pending'))).to be true
    end
  end

  describe '#payment_intent_accepted?' do
    subject { gateway.payment_intent_accepted?(stripe_payment_intent) }

    let(:stripe_payment_intent) do
      Stripe::StripeObject.construct_from(
        id: 'pi_123',
        status: payment_intent_status,
        capture_method: capture_method,
        payment_method: {
          type: payment_method_type
        }
      )
    end
    let(:capture_method) { 'automatic' }

    context 'for a card payment method' do
      let(:payment_method_type) { 'card' }

      context 'when the payment intent is succeeded' do
        let(:payment_intent_status) { 'succeeded' }

        it { is_expected.to be(true) }
      end

      context 'when the payment intent is processing' do
        let(:payment_intent_status) { 'processing' }

        it { is_expected.to be(false) }
      end

      context 'when the payment intent status is requires_action' do
        let(:payment_intent_status) { 'requires_action' }

        it { is_expected.to be(false) }
      end

      context 'when the payment intent is failed' do
        let(:payment_intent_status) { 'failed' }

        it { is_expected.to be(false) }
      end

      context 'when the payment intent status is requires_capture' do
        let(:payment_intent_status) { 'requires_capture' }

        context 'when capture_method is manual' do
          let(:capture_method) { 'manual' }

          it { is_expected.to be(true) }
        end

        context 'when capture_method is automatic' do
          let(:capture_method) { 'automatic' }

          it { is_expected.to be(false) }
        end
      end
    end

    context 'for a sepa debit payment method' do
      let(:payment_method_type) { 'sepa_debit' }

      context 'when the payment intent is succeeded' do
        let(:payment_intent_status) { 'succeeded' }

        it { is_expected.to be(true) }
      end

      context 'when the payment intent is processing' do
        let(:payment_intent_status) { 'processing' }

        it { is_expected.to be(true) }
      end

      context 'when the payment intent status is requires_action' do
        let(:payment_intent_status) { 'requires_action' }

        it { is_expected.to be(false) }
      end

      context 'when the payment intent is failed' do
        let(:payment_intent_status) { 'failed' }

        it { is_expected.to be(false) }
      end
    end

    context 'for a bank transfer payment method' do
      let(:payment_method_type) { 'customer_balance' }

      context 'when the payment intent is succeeded' do
        let(:payment_intent_status) { 'succeeded' }

        it { is_expected.to be(true) }
      end

      context 'when the payment intent is processing' do
        let(:payment_intent_status) { 'processing' }

        it { is_expected.to be(false) }
      end

      context 'when the payment intent status is requires_action' do
        let(:payment_intent_status) { 'requires_action' }

        it { is_expected.to be(true) }
      end

      context 'when the payment intent is failed' do
        let(:payment_intent_status) { 'failed' }

        it { is_expected.to be(false) }
      end
    end

    context 'for a us bank account payment method' do
      let(:payment_method_type) { 'us_bank_account' }

      context 'when the payment intent is succeeded' do
        let(:payment_intent_status) { 'succeeded' }

        it { is_expected.to be(true) }
      end

      context 'when the payment intent is processing' do
        let(:payment_intent_status) { 'processing' }

        it { is_expected.to be(true) }
      end

      context 'when the payment intent status is requires_action' do
        let(:payment_intent_status) { 'requires_action' }

        it { is_expected.to be(true) }
      end

      context 'when the payment intent is failed' do
        let(:payment_intent_status) { 'failed' }

        it { is_expected.to be(false) }
      end
    end
  end

  describe '#payment_intent_charge_not_required?' do
    subject { gateway.payment_intent_charge_not_required?(stripe_payment_intent) }

    let(:stripe_payment_intent) do
      Stripe::StripeObject.construct_from(
        id: 'pi_123',
        status: 'succeeded',
        payment_method: stripe_payment_method
      )
    end

    let(:stripe_payment_method) do
      { type: payment_method_type }
    end

    context 'for a card payment method' do
      let(:payment_method_type) { 'card' }

      it { is_expected.to be(false) }
    end

    context 'for a customer_balance payment method' do
      let(:payment_method_type) { 'customer_balance' }

      it { is_expected.to be(true) }
    end

    context 'for a us_bank_account payment method' do
      let(:payment_method_type) { 'us_bank_account' }

      it { is_expected.to be(true) }
    end

    context 'when the payment method is not expanded' do
      let(:stripe_payment_method) { 'pm_1234567890' }

      it { is_expected.to be(false) }
    end

    context 'when the payment method type is not provided' do
      let(:stripe_payment_method) { nil }

      it { is_expected.to be(false) }
    end
  end

  describe '#payment_intent_manual_capture?' do
    subject { gateway.payment_intent_manual_capture?(stripe_pi) }

    let(:stripe_pi) { Stripe::StripeObject.construct_from(id: 'pi_x', capture_method: capture_method) }

    context 'when capture_method is manual' do
      let(:capture_method) { 'manual' }

      it { is_expected.to be(true) }
    end

    context 'when capture_method is automatic' do
      let(:capture_method) { 'automatic' }

      it { is_expected.to be(false) }
    end

    context 'when capture_method is missing' do
      let(:stripe_pi) { Stripe::StripeObject.construct_from(id: 'pi_x') }

      it { is_expected.to be(false) }
    end
  end

  describe '#payment_intent_requires_capture?' do
    subject { gateway.payment_intent_requires_capture?(stripe_pi) }

    let(:stripe_pi) { Stripe::StripeObject.construct_from(id: 'pi_x', status: status) }

    context 'when status is requires_capture' do
      let(:status) { 'requires_capture' }

      it { is_expected.to be(true) }
    end

    context 'when status is succeeded' do
      let(:status) { 'succeeded' }

      it { is_expected.to be(false) }
    end
  end

  describe '#webhook_url' do
    subject { gateway.webhook_url }

    it 'returns the core payment webhook url' do
      expect(subject).to eq("#{store.formatted_url_or_custom_domain}/api/v3/webhooks/payments/#{gateway.prefixed_id}")
    end

    it 'is an absolute url when the store url is a bare host' do
      store.update!(url: 'shop.example.com')

      expect(URI.parse(subject).scheme).to be_present
    end
  end

  describe '#gateway_dashboard_payment_url' do
    subject { gateway.gateway_dashboard_payment_url(payment) }

    let(:payment) do
      Spree::Payment.new(
        order: spree_orders(:placed),
        payment_method: spree_payment_methods(:credit_card),
        source: spree_credit_cards(:ready_to_ship),
        amount: 45.75,
        response_code: 'pi_123'
      )
    end

    it 'links to the test dashboard for a test key' do
      gateway.preferred_secret_key = 'sk_test_123'

      expect(subject).to eq('https://dashboard.stripe.com/test/payments/pi_123')
    end

    it 'links to the live dashboard for a live key' do
      gateway.preferred_secret_key = 'sk_live_123'

      expect(subject).to eq('https://dashboard.stripe.com/payments/pi_123')
    end

    it 'returns nil without a transaction id' do
      payment.response_code = nil

      expect(subject).to be_nil
    end
  end

  describe 'creating the payment intent' do
    subject { gateway.send(:create_payment_intent, amount, order) }

    let(:order) { spree_orders(:draft) }

    let(:payment_intent_id) { 'pi_3QXmfC2ESifGlJez0qSmz8Vf' }

    it 'creates a payment intent' do
      VCR.use_cassette('create_payment_intent') do
        expect(subject.success?).to be(true)
        expect(subject.authorization).to eq(payment_intent_id)
      end
    end

    context 'when shipping address is invalid' do
      let(:order) do
        Spree::Order.new(
          store: store,
          customer: spree_customers(:jane),
          email: 'jane@example.com',
          currency: 'USD',
          bill_address: spree_addresses(:home),
          ship_address: Spree::Address.new(
            first_name: 'John',
            last_name: 'Doe',
            city: 'New York',
            country_code: 'US',
            state_code: 'NY',
            postal_code: '10118',
            company: 'Company',
            phone: '555-555-0199',
            address1: nil
          )
        )
      end

      let(:payment_intent_id) { 'pi_3QY1a32ESifGlJez0k9YRZnS' }

      it 'creates the payment intent without shipping address' do
        VCR.use_cassette('create_payment_intent_invalid_address') do
          expect(subject.success?).to be(true)
          expect(subject.authorization).to eq(payment_intent_id)
          expect(subject.params['shipping']).to be_nil
        end
      end

      # Validating the live record would leave its errors populated for the
      # caller, so the check runs against a duplicate.
      it 'leaves the order address errors untouched' do
        VCR.use_cassette('create_payment_intent_invalid_address') do
          subject

          expect(order.ship_address.errors).to be_empty
        end
      end
    end

    context 'when the gateway captures manually' do
      before { gateway.update!(capture_method: 'manual') }

      it 'asks Stripe for manual capture' do
        VCR.use_cassette('create_payment_intent_manual_capture') do
          expect(subject.success?).to be(true)
          expect(subject.params['capture_method']).to eq('manual')
          expect(subject.params['status']).to eq('requires_payment_method')
        end
      end
    end

    context 'when the gateway captures at checkout' do
      before { gateway.update!(capture_method: 'checkout') }

      it 'leaves the capture method to Stripe' do
        VCR.use_cassette('create_payment_intent') do
          expect(subject.success?).to be(true)
          expect(subject.params['capture_method']).to eq('automatic')
        end
      end
    end
  end

  describe 'updating the payment intent' do
    subject { gateway.send(:update_payment_intent, payment_intent_id, amount, order.currency, order, payment_method_id) }

    let!(:gateway_customer) do
      Spree::GatewayCustomer.create!(
        customer: order.customer,
        payment_method: gateway,
        profile_id: customer_id
      )
    end
    let(:order) { spree_orders(:draft) }

    let(:amount) { 4000 }
    let(:payment_method_id) { nil }

    let(:customer_id) { 'cus_RQdclxFVLH4oau' }
    let(:payment_intent_id) { 'pi_3QY2qD2ESifGlJez0VuzXjwK' }

    context 'when the amount is different' do
      let(:amount) { 6000 }

      it 'updates the payment intent with a new amount' do
        VCR.use_cassette('update_payment_intent_new_amount') do
          expect(subject.success?).to be(true)
          expect(subject.authorization).to eq(payment_intent_id)
          expect(subject.params['amount']).to eq(6000)
        end
      end
    end

    context 'when the shipping address is different' do
      let(:address) do
        Spree::Address.create!(
          company: 'Company',
          phone: '555-555-0199',
          country_code: usa_country.iso,
          state_code: california_state.abbr,
          first_name: 'Jane',
          last_name: 'Zoe',
          address1: '100 California Street',
          address2: nil,
          city: 'San Francisco',
          postal_code: '94111'
        )
      end

      let(:usa_country) { Spree::Country.by_iso('US') }
      let(:california_state) { usa_country.states.find { |state| state.abbr == 'CA' } }

      before do
        order.update!(shipping_address: address)
      end

      it 'updates the payment intent with a new address' do
        VCR.use_cassette('update_payment_intent_new_address') do
          expect(subject.success?).to be(true)
          expect(subject.authorization).to eq(payment_intent_id)

          expect(subject.params['shipping']['name']).to eq('Jane Zoe')
          expect(subject.params['shipping']['address']).to eq(
            'city' => 'San Francisco',
            'country' => 'US',
            'line1' => '100 California Street',
            'line2' => nil,
            'postal_code' => '94111',
            'state' => 'CA'
          )
        end
      end
    end

    context 'when giving a payment method' do
      let(:payment_method_id) { 'pm_1QXmPJ2ESifGlJezC2py6ZqS' }

      it 'updates the payment intent with a payment method' do
        VCR.use_cassette('update_payment_intent_payment_method') do
          expect(subject.success?).to be(true)
          expect(subject.authorization).to eq(payment_intent_id)
          expect(subject.params['payment_method']).to eq(payment_method_id)
        end
      end
    end
  end

  describe '#cancel' do
    subject { gateway.cancel(payment_intent_id, payment) }

    let!(:refund_reason) { Spree::RefundReason.first || Spree::RefundReason.create!(name: 'Return processing') }

    context 'when payment is completed' do
      let!(:order) { spree_orders(:empty).tap { |order| order.update!(total: 10, customer: spree_customers(:jane)) } }
      let!(:gateway_customer) do
        Spree::GatewayCustomer.create!(
          profile_id: 'cus_2',
          customer: order.customer,
          payment_method: gateway
        )
      end

      let!(:payment) do
        Spree::Payment.create!(
          source: spree_credit_cards(:ready_to_ship),
          status: 'completed',
          order: order,
          payment_method: gateway,
          amount: 10.0,
          response_code: payment_intent_id
        )
      end
      let!(:refund) do
        Spree::Refund.create!(
          transaction_id: 'refund-1',
          reason: Spree::RefundReason.create!(name: 'Goodwill 1'),
          status: 'completed',
          payment: payment,
          amount: 2.0
        )
      end

      let(:payment_intent_id) { 'pi_3QXmL12ESifGlJez0v0B8tUn' }

      it 'creates a refund with credit_allowed_amount' do
        VCR.use_cassette('create_refund') do
          expect { subject }.to change(Spree::Refund, :count).by(1)

          expect(payment.refunds.last.amount).to eq(8.0)

          expect(subject.success?).to be(true)
          expect(subject.authorization).to eq(payment_intent_id)
        end
      end

      it 'keeps the payment completed, with the refund recorded, when an order is canceled' do
        VCR.use_cassette('create_refund') do
          payment.cancel!(refund: true)

          expect(payment.reload).to be_completed
          expect(payment.refunds.sum(:amount)).to eq(10.0)
        end
      end

      # Stripe cannot void a drawn charge, so it refunds on cancellation — but
      # an operator who asked to keep the money must not have it sent back
      # anyway.
      context 'when the caller asked to keep the money' do
        subject { gateway.cancel(payment_intent_id, payment, refund: false) }

        it 'leaves the charge standing' do
          expect { subject }.not_to change(Spree::Refund, :count)

          expect(subject.success?).to be true
          expect(subject.authorization).to eq(payment_intent_id)
        end

        it 'keeps the payment completed' do
          payment.cancel!(refund: false)

          expect(payment.reload).to be_completed
        end
      end

      context 'if amount to refund is zero' do
        let!(:refund) do
          Spree::Refund.create!(
            transaction_id: 'refund-2',
            reason: Spree::RefundReason.create!(name: 'Goodwill 2'),
            status: 'completed',
            payment: payment,
            amount: payment.amount
          )
        end

        it 'does not create refund' do
          expect { subject }.not_to change(Spree::Refund, :count)

          expect(subject.success?).to be true
          expect(subject.authorization).to eq(payment_intent_id)
        end
      end
    end

    context 'when payment is not completed' do
      let!(:payment) do
        Spree::Payment.create!(
          order: spree_orders(:placed),
          payment_method: spree_payment_methods(:credit_card),
          source: spree_credit_cards(:ready_to_ship),
          amount: 45.75,
          response_code: payment_intent_id
        )
      end

      let(:payment_intent_id) { 'pi_3QY1o72ESifGlJez06ZbKHjy' }

      it 'cancels the payment intent' do
        VCR.use_cassette('cancel_payment_intent') do
          expect { subject }.not_to change(Spree::Refund, :count)

          expect(subject.success?).to be(true)
          expect(subject.authorization).to eq(payment_intent_id)
          expect(subject.params['status']).to eq('canceled')
        end
      end
    end
  end

  describe '#credit' do
    subject { gateway.credit(Spree::Money.new(BigDecimal(amount_in_cents) / 100, currency: 'USD'), nil, payment_intent_id, {}) }

    let(:amount_in_cents) { 800 }
    let(:payment_intent_id) { 'pi_3QXmL12ESifGlJez0v0B8tUn' }

    let(:refund_id) { 're_3QXmL12ESifGlJez0GcOBHng' }

    it 'refunds some of the payment amount' do
      VCR.use_cassette('create_refund') do
        expect(subject.success?).to be(true)
        expect(subject.authorization).to eq(refund_id)

        expect(subject.params['id']).to eq(refund_id)
        expect(subject.params['status']).to eq('succeeded')
        expect(subject.params['payment_intent']).to eq(payment_intent_id)
        expect(subject.params['object']).to eq('refund')
        expect(subject.params['amount']).to eq(800)
      end
    end
  end

  describe '#void' do
    subject(:void) { gateway.void(payment_intent_id, nil, nil) }

    let(:payment_intent_id) { 'pi_3QY1o72ESifGlJez06ZbKHjy' }

    it 'voids the payment intent' do
      VCR.use_cassette('cancel_payment_intent') do
        expect(void.success?).to be(true)
        expect(void.authorization).to eq(payment_intent_id)
      end
    end

    context 'when no response code is provided' do
      let(:payment_intent_id) { nil }

      it 'returns a failure' do
        expect(void.success?).to be(false)
        expect(void.message).to eq('Response code is blank')
      end
    end
  end

  describe '#capture' do
    subject { gateway.capture(Spree::Money.new(BigDecimal(amount_in_cents) / 100, currency: 'USD'), payment_intent_id) }

    let(:amount_in_cents) { 1000 }

    # A manual-capture intent is bootstrapped on Stripe so it sits in
    # `requires_capture` before `gateway.capture(...)` runs. The cassette records
    # both, which is faithful to a real auth-then-capture flow.
    context 'when the payment intent is in requires_capture state' do
      let(:payment_intent_id) do
        Stripe::PaymentIntent.create(
          {
            amount: amount_in_cents,
            currency: 'usd',
            payment_method: 'pm_card_visa',
            confirm: true,
            capture_method: 'manual',
            automatic_payment_methods: { enabled: true, allow_redirects: 'never' }
          },
          { api_key: gateway.preferred_secret_key }
        ).id
      end

      it 'captures the payment intent through Stripe' do
        VCR.use_cassette('capture_payment_intent_requires_capture') do
          expect(subject.success?).to be(true)
          expect(subject.authorization).to eq(payment_intent_id)
          expect(subject.params['status']).to eq('succeeded')
          expect(subject.params['amount_received']).to eq(amount_in_cents)
        end
      end
    end

    context 'when the payment intent is already succeeded (idempotent capture)' do
      let(:payment_intent_id) do
        Stripe::PaymentIntent.create(
          {
            amount: amount_in_cents,
            currency: 'usd',
            payment_method: 'pm_card_visa',
            confirm: true,
            automatic_payment_methods: { enabled: true, allow_redirects: 'never' }
          },
          { api_key: gateway.preferred_secret_key }
        ).id
      end

      it 'returns the existing payment intent without re-capturing' do
        VCR.use_cassette('capture_payment_intent_already_succeeded') do
          expect(subject.success?).to be(true)
          expect(subject.params['status']).to eq('succeeded')
        end
      end
    end

    context 'when the payment intent is in an unsupported state' do
      let(:payment_intent_id) do
        Stripe::PaymentIntent.create(
          {
            amount: amount_in_cents,
            currency: 'usd',
            automatic_payment_methods: { enabled: true, allow_redirects: 'never' }
          },
          { api_key: gateway.preferred_secret_key }
        ).id
      end

      it 'raises a GatewayError' do
        VCR.use_cassette('capture_payment_intent_unsupported_state') do
          expect { subject }.to raise_error(Spree::Core::GatewayError, /Payment intent status is/)
        end
      end
    end
  end

  describe '#purchase' do
    subject { gateway.purchase(amount_in_cents, credit_card, gateway_options) }

    let(:amount_in_cents) { 1000 }
    # What Spree::Payment::GatewayOptions actually sends: the payment's own
    # number, which already names its order.
    let(:gateway_options) { { order_id: payment.number, payment_id: payment.number } }

    let!(:order) { spree_orders(:draft).tap { |order| order.update!(number: 'R111098765', customer: spree_customers(:jane)) } }
    let!(:gateway_customer) do
      Spree::GatewayCustomer.create!(
        profile_id: 'cus_3',
        customer: order.customer,
        payment_method: gateway
      )
    end
    let!(:credit_card) do
      Spree::CreditCard.create!(
        name: 'Spree Commerce',
        number: '4111111111111111',
        month: 12,
        year: 1.year.from_now.year,
        verification_value: 123,
        cc_type: 'visa',
        gateway_payment_profile_id: payment_method_id,
        payment_method: gateway
      )
    end
    let!(:payment) do
      Spree::Payment.create!(
        number: 'ABC1DEF2',
        amount: order.total,
        payment_method: gateway,
        order: order,
        source: credit_card,
        response_code: payment_intent_id
      )
    end

    let(:payment_method_id) { 'pm_1QXmPJ2ESifGlJezC2py6ZqS' }
    let(:payment_intent_id) { 'pi_3QY1y22ESifGlJez12haN8ah' }

    it 'reads back the already confirmed payment intent' do
      VCR.use_cassette('create_payment_intent_with_payment_method') do
        expect(subject.success?).to be true

        expect(subject.authorization).to eq(payment_intent_id)
        expect(subject.params['status']).to eq('succeeded')
        expect(subject.params['amount']).to eq(amount_in_cents)
      end
    end

    context 'when no payment number is supplied' do
      let(:gateway_options) { { order_id: nil, payment_id: nil } }

      it 'returns failure' do
        expect(subject.success?).to be(false)
        expect(subject.message).to eq('Payment number is invalid')
      end
    end

    context 'when the payment number does not resolve' do
      let(:gateway_options) { { order_id: 'missing', payment_id: 'missing' } }

      it 'returns failure' do
        expect(subject.success?).to be(false)
        expect(subject.message).to eq('Payment not found')
      end
    end

    # A 6.0 payment stores no number at all — the column is NULL and the
    # number is derived — so the lookup has to resolve through the prefixed
    # id the gateway options now carry.
    context 'when the payment has no stored number (6.0 row)' do
      let(:gateway_options) do
        { order_id: payment.number, payment_id: payment.number, payment_prefixed_id: payment.prefixed_id }
      end

      before { payment.update_columns(number: nil) }

      it 'resolves the payment by its prefixed id' do
        VCR.use_cassette('create_payment_intent_with_payment_method') do
          expect(subject.success?).to be(true)
        end
      end
    end

    context "when the prefixed id names another gateway's payment" do
      let(:other_gateway) do
        SpreeStripe::Gateway.create!(
          name: 'Stripe 2',
          preferences: { publishable_key: ENV.fetch('STRIPE_PUBLISHABLE_KEY', 'pk_test_1234567890'),
                         secret_key: ENV.fetch('STRIPE_SECRET_KEY', 'sk_test_1234567890') },
          store: store
        )
      end
      let!(:other_payment) do
        Spree::Payment.create!(
          amount: order.total,
          payment_method: other_gateway,
          order: order,
          source: credit_card,
          response_code: payment_intent_id
        )
      end
      let(:gateway_options) do
        { order_id: nil, payment_id: nil, payment_prefixed_id: other_payment.prefixed_id }
      end

      before { other_payment.update_columns(number: nil) }

      it 'does not resolve it' do
        expect(subject.success?).to be(false)
        expect(subject.message).to eq('Payment number is invalid')
      end
    end

    # Derived numbers contain the order number and a hyphen (`R1001-P1`), so a
    # gateway that splits on the hyphen looks up the wrong record entirely.
    context 'when the payment carries a derived, hyphenated number' do
      let!(:payment) do
        Spree::Payment.create!(
          number: "#{order.number}-P1",
          amount: order.total,
          payment_method: gateway,
          order: order,
          source: credit_card,
          response_code: payment_intent_id
        )
      end

      it 'resolves the payment' do
        VCR.use_cassette('create_payment_intent_with_payment_method') do
          expect(subject.success?).to be(true)
        end
      end
    end

    # Core already refuses to attach another store's payment method to an
    # order, so the lookup is scoped to this gateway's own payments as defence
    # in depth rather than the only guard.
    context 'when the number belongs to another gateway' do
      let(:other_gateway) do
        SpreeStripe::Gateway.create!(
          name: 'Stripe 3',
          preferences: { publishable_key: ENV.fetch('STRIPE_PUBLISHABLE_KEY', 'pk_test_1234567890'),
                         secret_key: ENV.fetch('STRIPE_SECRET_KEY', 'sk_test_1234567890') },
          store: store
        )
      end
      let!(:other_payment) do
        Spree::Payment.create!(
          number: 'OTHER123',
          amount: order.total,
          payment_method: other_gateway,
          order: order,
          source: credit_card,
          response_code: payment_intent_id
        )
      end
      let(:gateway_options) { { order_id: other_payment.number, payment_id: other_payment.number } }

      it 'does not resolve it' do
        expect(subject.success?).to be(false)
        expect(subject.message).to eq('Payment not found')
      end
    end

    context 'when the card was never saved to Stripe' do
      let(:payment_intent_id) { nil }
      let!(:credit_card) do
        Spree::CreditCard.create!(
          name: 'Spree Commerce',
          number: '4111111111111111',
          month: 12,
          year: 1.year.from_now.year,
          verification_value: 123,
          cc_type: 'visa',
          gateway_payment_profile_id: nil,
          payment_method: gateway
        )
      end

      it 'refuses it' do
        expect(subject.success?).to be(false)
        expect(subject.message).to eq(I18n.t('spree.stripe.payment_errors.saved_payment_method_required'))
      end
    end

    # A payment staff added to an order: no session ever created an intent.
    context 'when a saved card has no payment intent' do
      let(:payment_intent_id) { nil }
      let(:new_intent_id) { 'pi_off_session' }
      let!(:credit_card) do
        Spree::CreditCard.create!(
          name: 'Spree Commerce',
          number: '4111111111111111',
          month: 12,
          year: 1.year.from_now.year,
          verification_value: 123,
          cc_type: 'visa',
          customer: order.customer,
          gateway_payment_profile_id: payment_method_id,
          gateway_customer_profile_id: 'cus_saved',
          payment_method: gateway
        )
      end
      let(:unconfirmed_intent) do
        Stripe::StripeObject.construct_from(id: new_intent_id, status: 'requires_confirmation', capture_method: 'automatic')
      end
      let(:confirmed_intent) do
        Stripe::StripeObject.construct_from(id: new_intent_id, status: 'succeeded', capture_method: 'automatic')
      end

      before do
        allow(gateway).to receive(:create_payment_intent).with(
          anything,
          payment.owner,
          payment_method_id: payment_method_id,
          customer_profile_id: credit_card.gateway_customer_profile_id
        ).and_return(Spree::PaymentResponse.new(true, nil, {}, authorization: new_intent_id))
        allow(gateway).to receive(:retrieve_payment_intent).with(new_intent_id).and_return(unconfirmed_intent)
      end

      it 'stores the unconfirmed intent and confirms it off-session' do
        expect(gateway).to receive(:confirm_payment_intent).with(
          new_intent_id, payment_method_id: payment_method_id, off_session: true
        ).and_return(confirmed_intent)

        expect(subject.success?).to be(true)
        expect(payment.reload.response_code).to eq(new_intent_id)
      end

      # Spree records an authorization as held money, so Stripe must hold it
      # even on a method that captures at checkout.
      it 'holds the money for an authorization, whatever the method captures at' do
        allow(gateway).to receive(:capture_at_checkout?).and_return(true)
        expect(gateway).to receive(:create_payment_intent).with(
          anything, payment.owner,
          payment_method_id: payment_method_id, customer_profile_id: credit_card.gateway_customer_profile_id, manual_capture: true
        ).and_return(Spree::PaymentResponse.new(true, nil, {}, authorization: new_intent_id))
        manual_intent = Stripe::StripeObject.construct_from(id: new_intent_id, status: 'requires_confirmation', capture_method: 'manual')
        allow(gateway).to receive(:retrieve_payment_intent).with(new_intent_id).and_return(manual_intent)
        allow(gateway).to receive(:confirm_payment_intent).and_return(
          Stripe::StripeObject.construct_from(id: new_intent_id, status: 'requires_capture', capture_method: 'manual')
        )
        expect(Stripe::PaymentIntent).not_to receive(:update)

        expect(gateway.authorize(amount_in_cents, credit_card, gateway_options)).to be_success
      end

      it 'turns a declined charge into an authorization on a retry that asks for one' do
        payment.update_columns(response_code: new_intent_id)
        expect(Stripe::PaymentIntent).to receive(:update).with(new_intent_id, { capture_method: 'manual' }, anything)
        allow(gateway).to receive(:confirm_payment_intent).and_return(
          Stripe::StripeObject.construct_from(id: new_intent_id, status: 'requires_capture', capture_method: 'manual')
        )

        expect(gateway.authorize(amount_in_cents, credit_card, gateway_options)).to be_success
      end

      it 'takes the money Stripe holds for an admin charge when it is purchased' do
        payment.update_columns(response_code: new_intent_id)
        held = Stripe::StripeObject.construct_from(id: new_intent_id, status: 'requires_capture', capture_method: 'manual')
        allow(gateway).to receive(:retrieve_payment_intent).with(new_intent_id).and_return(held)
        expect(gateway).to receive(:capture_payment_intent).with(new_intent_id, 1000).and_return(confirmed_intent)
        expect(gateway).not_to receive(:confirm_payment_intent)

        response = gateway.purchase(Spree::Money.new(10, currency: 'USD'), credit_card, gateway_options)

        expect(response).to be_success
        expect(response.params['status']).to eq('succeeded')
      end

      it 'confirms the same intent after a decline' do
        attempts = 0
        allow(gateway).to receive(:confirm_payment_intent).with(
          new_intent_id, payment_method_id: payment_method_id, off_session: true
        ) do
          attempts += 1
          raise Spree::Core::GatewayError, 'Your card has insufficient funds.' if attempts == 1

          confirmed_intent
        end

        expect(subject.success?).to be(false)
        expect(payment.reload.response_code).to eq(new_intent_id)

        retry_result = gateway.purchase(amount_in_cents, credit_card, gateway_options)

        expect(retry_result.success?).to be(true)
        expect(gateway).to have_received(:create_payment_intent).once
        expect(attempts).to eq(2)
      end

      describe 'failure kinds' do
        def card_error(code:, decline_code: nil)
          body = { error: { code: code, decline_code: decline_code }.compact }
          Stripe::CardError.new('Your card was declined.', nil, code: code, json_body: body)
        end

        {
          'a decline with no reason' => [{ code: 'card_declined', decline_code: 'generic_decline' }, :declined],
          'a decline code Spree does not know' => [{ code: 'card_declined', decline_code: 'no_action_taken' }, :declined],
          'a card without the funds' => [{ code: 'card_declined', decline_code: 'insufficient_funds' }, :insufficient_funds],
          'a bank asking for the buyer' => [{ code: 'authentication_required' }, :authentication_required],
          'a bank asking for the buyer, as a decline code' => [
            { code: 'card_declined', decline_code: 'authentication_required' }, :authentication_required
          ],
          'a buyer who failed the check' => [{ code: 'payment_intent_authentication_failure' }, :authentication_failed],
          'a wrong security code' => [{ code: 'incorrect_cvc' }, :incorrect_cvc],
          'a wrong postal code' => [{ code: 'incorrect_zip' }, :incorrect_postal_code],
          'an expired card' => [{ code: 'expired_card' }, :expired_card],
          'a card reported lost' => [{ code: 'card_declined', decline_code: 'lost_card' }, :lost_or_stolen],
          'a card its bank restricted' => [{ code: 'card_declined', decline_code: 'restricted_card' }, :source_invalid],
          'a buyer who stopped paying the merchant' => [
            { code: 'card_declined', decline_code: 'revocation_of_authorization' }, :authorization_revoked
          ],
          'a charge Stripe suspects is fraud' => [{ code: 'card_declined', decline_code: 'fraudulent' }, :fraud_suspected],
          'a card on the merchant block list' => [{ code: 'card_declined', decline_code: 'merchant_blacklist' }, :risk_rule],
          'an issuer that could not be reached' => [{ code: 'card_declined', decline_code: 'issuer_not_available' }, :issuer_unavailable],
          'an error processing the card' => [{ code: 'processing_error' }, :processing_error],
          'an amount below the minimum' => [{ code: 'amount_too_small' }, :amount_too_small]
        }.each do |description, (error, kind)|
          it "answers #{kind} for #{description}" do
            allow(gateway).to receive(:send_request).and_call_original
            allow(gateway).to receive(:confirm_payment_intent) do
              gateway.send(:protect_from_error) { raise card_error(**error) }
            end

            expect(subject.success?).to be(false)
            expect(subject.failure_kind).to eq(kind)
          end
        end

        it "keeps Stripe's decline code, which says more than the error code" do
          allow(gateway).to receive(:confirm_payment_intent) do
            gateway.send(:protect_from_error) { raise card_error(code: 'card_declined', decline_code: 'insufficient_funds') }
          end

          expect(subject.reason_code).to eq('insufficient_funds')
        end

        it "keeps Stripe's error code when it gave no decline code" do
          allow(gateway).to receive(:confirm_payment_intent) do
            gateway.send(:protect_from_error) { raise card_error(code: 'expired_card') }
          end

          expect(subject.reason_code).to eq('expired_card')
        end

        it 'reads the kind from an intent that was refused without raising' do
          refused = Stripe::StripeObject.construct_from(
            id: new_intent_id, status: 'requires_payment_method', capture_method: 'automatic', payment_method_types: ['card'],
            last_payment_error: { code: 'card_declined', decline_code: 'lost_card', message: 'Your card was declined.' }
          )
          allow(gateway).to receive(:confirm_payment_intent).and_return(refused)

          expect(subject.success?).to be(false)
          expect(subject.message).to eq('Your card was declined.')
          expect(subject.failure_kind).to eq(:lost_or_stolen)
          expect(subject.reason_code).to eq('lost_card')
        end

        %w[payment_method customer].each do |param|
          it "answers source_invalid when the saved #{param} is gone" do
            missing = Stripe::InvalidRequestError.new("No such #{param}", param, code: 'resource_missing')
            allow(gateway).to receive(:confirm_payment_intent) { gateway.send(:protect_from_error) { raise missing } }

            expect(subject.failure_kind).to eq(:source_invalid)
          end
        end

        it 'answers action_required when the confirmed intent still waits on the buyer' do
          waiting = Stripe::StripeObject.construct_from(id: new_intent_id, status: 'requires_action', capture_method: 'automatic',
                                                        payment_method_types: ['card'])
          allow(gateway).to receive(:confirm_payment_intent).and_return(waiting)

          expect(subject.success?).to be(false)
          expect(subject.failure_kind).to eq(:action_required)
        end
      end

      context 'when the saved card has no Stripe customer' do
        let!(:credit_card) do
          Spree::CreditCard.create!(
            name: 'Spree Commerce',
            number: '4111111111111111',
            month: 12,
            year: 1.year.from_now.year,
            verification_value: 123,
            cc_type: 'visa',
            customer: order.customer,
            gateway_payment_profile_id: payment_method_id,
            gateway_customer_profile_id: nil,
            payment_method: gateway
          )
        end

        it 'refuses it without calling Stripe' do
          expect(subject.success?).to be(false)
          expect(subject.message).to eq(I18n.t('spree.stripe.payment_errors.saved_payment_method_required'))
          expect(gateway).not_to have_received(:create_payment_intent)
        end
      end

      # The order's customer was changed after the payment was added.
      context 'when the card belongs to another customer' do
        let!(:credit_card) do
          Spree::CreditCard.create!(
            name: 'Spree Commerce',
            number: '4111111111111111',
            month: 12,
            year: 1.year.from_now.year,
            verification_value: 123,
            cc_type: 'visa',
            customer: spree_customers(:sam),
            gateway_payment_profile_id: payment_method_id,
            gateway_customer_profile_id: 'cus_saved',
            payment_method: gateway
          )
        end

        it 'refuses it without calling Stripe' do
          expect(subject.success?).to be(false)
          expect(subject.message).to eq(I18n.t('spree.stripe.payment_errors.saved_payment_method_required'))
          expect(gateway).not_to have_received(:create_payment_intent)
        end
      end

      # Removing a card only marks it deleted, and the payment still loads it.
      context 'when the customer removed the card after the payment was added' do
        before { credit_card.destroy }

        it 'refuses it without calling Stripe' do
          expect(subject.success?).to be(false)
          expect(subject.message).to eq(I18n.t('spree.stripe.payment_errors.saved_payment_method_required'))
          expect(gateway).not_to have_received(:create_payment_intent)
        end
      end

      it 'refuses a retry once the order has moved to another customer' do
        allow(gateway).to receive(:confirm_payment_intent).and_raise(Spree::Core::GatewayError, 'Your card was declined.')
        expect(subject.success?).to be(false)

        order.update_columns(customer_id: spree_customers(:sam).id)
        retry_result = gateway.purchase(amount_in_cents, credit_card, gateway_options)

        expect(retry_result.message).to eq(I18n.t('spree.stripe.payment_errors.saved_payment_method_required'))
        expect(gateway).to have_received(:confirm_payment_intent).once
      end

      # Staff added the payment to an order already placed and capture it, on
      # a method that captures later: a method that captures at checkout
      # charges it in one call instead.
      it 'charges the card off-session, then captures it' do
        allow(gateway).to receive(:capture_at_checkout?).and_return(false)
        # Authorized first, so the intent holds the money.
        allow(gateway).to receive(:create_payment_intent).with(anything, anything, hash_including(manual_capture: true)).
          and_return(Spree::PaymentResponse.new(true, nil, {}, authorization: new_intent_id))
        authorized_intent = Stripe::StripeObject.construct_from(id: new_intent_id, status: 'requires_capture',
                                                                capture_method: 'manual')
        held_unconfirmed = Stripe::StripeObject.construct_from(id: new_intent_id, status: 'requires_confirmation',
                                                               capture_method: 'manual')
        allow(gateway).to receive(:retrieve_payment_intent).with(new_intent_id).and_return(held_unconfirmed, authorized_intent)
        allow(gateway).to receive(:confirm_payment_intent).with(
          new_intent_id, payment_method_id: payment_method_id, off_session: true
        ).and_return(authorized_intent)
        allow(gateway).to receive(:capture_payment_intent).with(new_intent_id, anything).and_return(confirmed_intent)

        # The workflow reads the gateway through the payment, so it gets the stubbed one.
        allow(payment.reload).to receive(:payment_method).and_return(gateway)
        result = Spree::Payments::Capture.call(payment: payment)

        expect(result).to be_success
        expect(payment.reload).to be_completed
        expect(payment.response_code).to eq(new_intent_id)
        expect(gateway).to have_received(:capture_payment_intent).once
      end

      it 'refuses a retry once the payment has no card' do
        allow(gateway).to receive(:confirm_payment_intent).and_raise(Spree::Core::GatewayError, 'Your card was declined.')
        expect(subject.success?).to be(false)

        payment.update_columns(source_id: nil, source_type: nil)
        retry_result = gateway.purchase(amount_in_cents, nil, gateway_options)

        expect(retry_result.message).to eq(I18n.t('spree.stripe.payment_errors.saved_payment_method_required'))
        expect(gateway).to have_received(:confirm_payment_intent).once
      end
    end

    context 'when the merchant charges a source with no saved payment method' do
      let(:gateway_options) { { order_id: payment.number, payment_id: payment.number, initiator: :merchant } }
      let!(:credit_card) do
        Spree::CreditCard.create!(
          name: 'Spree Commerce',
          number: '4111111111111111',
          month: 12,
          year: 1.year.from_now.year,
          verification_value: 123,
          cc_type: 'visa',
          gateway_payment_profile_id: nil,
          payment_method: gateway
        )
      end

      it 'fails as source_invalid without confirming anything' do
        allow(gateway).to receive(:retrieve_payment_intent).
          and_return(Stripe::StripeObject.construct_from(id: payment_intent_id, status: 'requires_confirmation', capture_method: 'automatic'))
        expect(gateway).not_to receive(:confirm_payment_intent)

        expect(subject.success?).to be(false)
        expect(subject.failure_kind).to eq(:source_invalid)
      end

      it 'still reads back an intent Stripe already accepted' do
        allow(gateway).to receive(:retrieve_payment_intent).
          and_return(Stripe::StripeObject.construct_from(id: payment_intent_id, status: 'succeeded', capture_method: 'automatic'))

        expect(subject.success?).to be(true)
      end
    end

    context 'when the merchant charges a session payment' do
      let(:gateway_options) { { order_id: payment.number, payment_id: payment.number, initiator: :merchant } }
      let(:unconfirmed_intent) do
        Stripe::StripeObject.construct_from(id: payment_intent_id, status: 'requires_confirmation', capture_method: 'automatic')
      end
      let(:confirmed_intent) do
        Stripe::StripeObject.construct_from(id: payment_intent_id, status: 'succeeded', capture_method: 'automatic')
      end

      before do
        allow(payment).to receive(:payment_session).and_return(Spree::PaymentSessions::Stripe.new(order: order, payment_method: gateway))
        allow(gateway).to receive(:retrieve_payment_intent).with(payment_intent_id).and_return(unconfirmed_intent)
        allow(gateway).to receive_message_chain(:payments, :find_by).and_return(payment)
      end

      it 'confirms it off-session' do
        expect(gateway).to receive(:confirm_payment_intent).with(
          payment_intent_id, payment_method_id: payment_method_id, off_session: true
        ).and_return(confirmed_intent)

        expect(subject.success?).to be(true)
      end
    end
  end

  # A card is saved, with its Stripe customer and payment method, when the
  # shopper checks out. Its payment method stays attached to that customer, so
  # adding a payment never creates or re-points one.
  describe '#create_profile' do
    let(:order) { spree_orders(:draft).tap { |order| order.update!(customer: spree_customers(:jane)) } }
    let(:credit_card) do
      Spree::CreditCard.create!(
        name: 'Spree Commerce',
        number: '4111111111111111',
        month: 12,
        year: 1.year.from_now.year,
        verification_value: 123,
        cc_type: 'visa',
        payment_method: gateway,
        gateway_payment_profile_id: nil,
        gateway_customer_profile_id: nil
      )
    end
    let(:payment) do
      Spree::Payment.create!(
        amount: 45.75,
        response_code: 'BGS-8',
        payment_method: gateway,
        order: order,
        source: credit_card
      )
    end

    it 'leaves the card as saved at checkout, without calling Stripe' do
      expect { gateway.create_profile(payment) }.not_to change(Spree::GatewayCustomer, :count)
      expect(credit_card.reload.gateway_customer_profile_id).to be_nil
    end
  end

  describe '#fetch_or_create_customer' do
    subject { gateway.fetch_or_create_customer(order: order, customer: customer) }

    let(:customer) { spree_customers(:jane) }
    let(:order) { nil }

    context 'when a gateway customer already exists' do
      let!(:gateway_customer) { Spree::GatewayCustomer.create!(profile_id: 'cus_4', customer: customer, payment_method: gateway) }

      it 'returns the existing record without calling Stripe' do
        expect { expect(subject).to eq(gateway_customer) }.not_to change(Spree::GatewayCustomer, :count)
      end
    end

    context 'when neither an order nor a customer is given' do
      let(:customer) { nil }

      it 'returns nil' do
        expect(subject).to be_nil
      end
    end
  end

  describe '#create_customer' do
    subject { gateway.create_customer(order: order, customer: customer) }

    let(:order) { spree_orders(:draft).tap { |order| order.update!(customer: customer, bill_address: bill_address, email: 'test@example.com') } }
    let(:customer) do
      Spree.customer_class.create!(
        password: 'secret123',
        email: 'test@example.com',
        first_name: 'Jane',
        last_name: 'Moe',
        bill_address: customer_bill_address
      )
    end

    let(:bill_address) do
      Spree::Address.create!(
        company: 'Company',
        country_code: usa_country.iso,
        state_code: california_state.abbr,
        city: 'San Francisco',
        address1: '100 California Street',
        address2: 'Apt 1',
        postal_code: '94111',
        first_name: 'John',
        last_name: 'Doe',
        phone: '1234567890'
      )
    end

    let(:customer_bill_address) do
      Spree::Address.create!(
        first_name: 'John',
        last_name: 'Doe',
        company: 'Company',
        phone: '555-555-0199',
        country_code: usa_country.iso,
        state_code: new_york_state.abbr,
        city: 'New York',
        address1: '100 Main Street',
        address2: 'Apt 2',
        postal_code: '10001'
      )
    end

    let(:usa_country) { Spree::Country.by_iso('US') }
    let(:california_state) { usa_country.states.find { |state| state.abbr == 'CA' } }
    let(:new_york_state) { usa_country.states.find { |state| state.abbr == 'NY' } }

    let(:gateway_customer) { Spree::GatewayCustomer.for_provider(SpreeStripe::Gateway).last }

    it 'creates a new Stripe customer and gateway customer record' do
      VCR.use_cassette('create_customer') do
        expect { subject }.to change(Spree::GatewayCustomer, :count).by(1)

        expect(subject).to eq(gateway_customer)
        expect(subject.customer).to eq(customer)
        expect(subject.profile_id).to eq(gateway_customer.profile_id)
        expect(subject.payment_method).to eq(gateway)
        expect(subject.persisted?).to be(true)
      end
    end

    it 'builds the Stripe payload from the order' do
      expect(SpreeStripe::CustomerPresenter).to receive(:new).with(
        name: order.name, email: order.email, address: bill_address
      ).and_call_original

      VCR.use_cassette('create_customer') { subject }
    end

    context 'when customer is nil' do
      let(:customer) { nil }
      let(:order) { spree_orders(:other_draft).tap { |order| order.update!(customer: nil, bill_address: bill_address, email: 'test@example.com') } }

      it 'creates a customer but does not save the gateway customer record' do
        VCR.use_cassette('create_customer') do
          expect { subject }.not_to change(Spree::GatewayCustomer, :count)

          expect(subject).to be_new_record
          expect(subject.customer).to be_nil
          expect(subject.profile_id).to be_present
          expect(subject.payment_method).to eq(gateway)
        end
      end
    end

    context 'when only a customer is provided' do
      subject { gateway.create_customer(customer: customer) }

      it 'creates a customer using only the customer information' do
        VCR.use_cassette('create_customer_based_on_user') do
          expect { subject }.to change(Spree::GatewayCustomer, :count).by(1)

          expect(subject).to eq(gateway_customer)
          expect(subject.customer).to eq(customer)
          expect(subject.persisted?).to be(true)
        end
      end

      it 'builds the Stripe payload from the customer' do
        expect(SpreeStripe::CustomerPresenter).to receive(:new).with(
          name: customer.full_name, email: customer.email, address: customer_bill_address
        ).and_call_original

        VCR.use_cassette('create_customer_based_on_user') { subject }
      end
    end

    context 'when the purchase is a cart' do
      let(:order) do
        spree_carts(:empty).tap { |cart| cart.update!(customer: customer, email: 'test@example.com', bill_address: bill_address) }
      end

      before do
        allow(Stripe::Customer).to receive(:create).and_return(double(id: 'cus_cart_123'))
      end

      it 'creates a Stripe customer from the cart' do
        expect { subject }.to change(Spree::GatewayCustomer, :count).by(1)
        expect(subject.customer).to eq(customer)
        expect(subject.profile_id).to eq('cus_cart_123')
        expect(subject.persisted?).to be(true)
      end

      it 'builds the Stripe payload from the cart' do
        expect(SpreeStripe::CustomerPresenter).to receive(:new).with(
          name: order.name, email: order.email, address: bill_address
        ).and_call_original

        subject
      end
    end
  end

  describe '#update_customer' do
    subject { gateway.update_customer(order: order, customer: customer) }

    let(:order) { spree_orders(:draft).tap { |order| order.update!(customer: customer, bill_address: bill_address) } }
    let(:customer) do
      Spree.customer_class.create!(
        password: 'secret123',
        email: 'test-updated@example.com',
        first_name: 'Jane',
        last_name: 'Moe',
        bill_address: customer_bill_address
      )
    end

    let(:bill_address) do
      Spree::Address.create!(
        company: 'Company',
        phone: '555-555-0199',
        country_code: usa_country.iso,
        state_code: california_state.abbr,
        city: 'San Francisco',
        address1: '200 California Street',
        address2: 'Apt 11',
        postal_code: '94112',
        first_name: 'John',
        last_name: 'Doe'
      )
    end

    let(:customer_bill_address) do
      Spree::Address.create!(
        first_name: 'John',
        last_name: 'Doe',
        company: 'Company',
        phone: '555-555-0199',
        country_code: usa_country.iso,
        state_code: new_york_state.abbr,
        city: 'New York',
        address1: '200 Main Street',
        address2: 'Apt 22',
        postal_code: '10002'
      )
    end

    let(:usa_country) { Spree::Country.by_iso('US') }
    let(:california_state) { usa_country.states.find { |state| state.abbr == 'CA' } }
    let(:new_york_state) { usa_country.states.find { |state| state.abbr == 'NY' } }

    let!(:gateway_customer) do
      Spree::GatewayCustomer.create!(
        customer: customer,
        profile_id: customer_id,
        payment_method: gateway
      )
    end
    let(:customer_id) { 'cus_SeIsxI1TG3dGJv' }

    it 'updates the existing Stripe customer' do
      VCR.use_cassette('update_customer') do
        expect { subject }.not_to change(Spree::GatewayCustomer, :count)

        expect(subject.id).to eq(customer_id)
      end
    end

    context 'when customer is nil' do
      let(:customer) { nil }
      let(:gateway_customer) { nil }
      let(:order) { spree_orders(:other_draft).tap { |order| order.update!(customer: nil, bill_address: bill_address) } }

      it 'does nothing' do
        expect(subject).to be_nil
      end
    end

    context 'when the gateway customer does not exist' do
      let(:gateway_customer) { nil }

      it 'does nothing' do
        expect(subject).to be_nil
      end
    end

    context 'when only a customer is provided' do
      subject { gateway.update_customer(customer: customer) }

      it 'updates the customer using only the customer information' do
        VCR.use_cassette('update_customer_based_on_user') do
          expect { subject }.not_to change(Spree::GatewayCustomer, :count)

          expect(subject.id).to eq(customer_id)
        end
      end
    end
  end

  describe '#risk_codes_for' do
    subject { gateway.risk_codes_for(source) }

    context 'with a credit card carrying Stripe checks' do
      let(:source) do
        Spree::CreditCard.new(
          payment_method: spree_payment_methods(:credit_card),
          name: 'Spree Commerce',
          number: '4111111111111111',
          month: 12,
          year: 1.year.from_now.year,
          verification_value: 123,
          cc_type: 'visa',
          metadata: {
            checks: {
              address_line1_check: 'pass',
              address_postal_code_check: 'fail',
              cvc_check: 'pass'
            }
          }
        )
      end

      it 'translates them to AVS and CVV response codes' do
        expect(subject).to eq(avs_response: 'A', cvv_response_code: 'M')
      end
    end

    # Street check, postal code check, AVS code. Stripe's unavailable,
    # unchecked and null all mean the check did not run.
    not_checked = ['unavailable', 'unchecked', nil]
    avs_cases = [%w[pass pass Y], %w[pass fail A], %w[fail pass Z], %w[fail fail N]] +
                not_checked.flat_map do |missing|
                  [['pass', missing, 'B'], ['fail', missing, 'N'], [missing, 'pass', 'P'], [missing, 'fail', 'N']]
                end +
                not_checked.product(not_checked).map { |street, postal| [street, postal, nil] }

    avs_cases.each do |street, postal, code|
      context "with street #{street.inspect} and postal code #{postal.inspect}" do
        let(:source) do
          Spree::CreditCard.new(
            payment_method: spree_payment_methods(:credit_card),
            name: 'Spree Commerce',
            number: '4111111111111111',
            month: 12,
            year: 1.year.from_now.year,
            verification_value: 123,
            cc_type: 'visa',
            metadata: { checks: { address_line1_check: street, address_postal_code_check: postal } }
          )
        end

        it "records AVS #{code.inspect}" do
          expect(subject[:avs_response]).to eq(code)
        end
      end
    end

    it 'covers every combination of Stripe check values' do
      values = ['pass', 'fail', *not_checked]
      expect(avs_cases.map { |street, postal, _| [street, postal] }).to match_array(values.product(values))
    end

    { 'pass' => 'M', 'fail' => 'N', 'unavailable' => nil, 'unchecked' => nil, nil => nil }.each do |check, code|
      context "with security code check #{check.inspect}" do
        let(:source) do
          Spree::CreditCard.new(
            payment_method: spree_payment_methods(:credit_card),
            name: 'Spree Commerce',
            number: '4111111111111111',
            month: 12,
            year: 1.year.from_now.year,
            verification_value: 123,
            cc_type: 'visa',
            metadata: { checks: { cvc_check: check } }
          )
        end

        it "records CVV #{code.inspect}" do
          expect(subject[:cvv_response_code]).to eq(code)
        end
      end
    end

    context 'when only the postal code was checked and passed' do
      let(:source) do
        Spree::CreditCard.new(
          payment_method: spree_payment_methods(:credit_card),
          name: 'Spree Commerce',
          number: '4111111111111111',
          month: 12,
          year: 1.year.from_now.year,
          verification_value: 123,
          cc_type: 'visa',
          metadata: { checks: { address_line1_check: nil, address_postal_code_check: 'pass', cvc_check: 'pass' } }
        )
      end

      it 'is not a risky payment' do
        payment = Spree::Payment.new(
          order: spree_orders(:placed),
          payment_method: spree_payment_methods(:credit_card),
          source: spree_credit_cards(:ready_to_ship),
          amount: 45.75,
          response_code: 'BGS-9',
          avs_response: subject[:avs_response],
          cvv_response_code: subject[:cvv_response_code]
        )

        expect(payment.is_avs_risky?).to be(false)
        expect(payment.is_cvv_risky?).to be(false)
      end
    end

    context 'with a credit card without checks' do
      let(:source) do
        Spree::CreditCard.new(
          payment_method: spree_payment_methods(:credit_card),
          name: 'Spree Commerce',
          number: '4111111111111111',
          month: 12,
          year: 1.year.from_now.year,
          verification_value: 123,
          cc_type: 'visa'
        )
      end

      it { is_expected.to be_nil }
    end

    context 'with a non-card source' do
      let(:source) { SpreeStripe::PaymentSources::Klarna.new }

      it { is_expected.to be_nil }
    end
  end

  describe '#create_payment_setup_session' do
    subject { gateway.create_payment_setup_session(customer: customer) }

    let(:customer) { spree_customers(:jane) }

    context 'when the customer has no saved Stripe customer' do
      it 'creates the gateway customer and a Stripe payment setup session' do
        VCR.use_cassette('create_payment_setup_session') do
          expect { subject }.to change(gateway.gateway_customers, :count).by(1).
            and change(Spree::PaymentSetupSession, :count).by(1)

          expect(subject).to be_a(Spree::PaymentSetupSessions::Stripe)
          expect(subject).to be_persisted
          expect(subject.customer).to eq(customer)
          expect(subject.payment_method).to eq(gateway)
          expect(subject.status).to eq('pending')
          expect(subject.external_id).to start_with('seti_')
          expect(subject.external_client_secret).to include('_secret_')
          expect(subject.external_data['customer_id']).to start_with('cus_')
          expect(subject.external_data['ephemeral_key_secret']).to start_with('ek_test_')
        end
      end
    end

    context 'when the customer has a saved Stripe customer' do
      let(:saved_customer_id) { 'cus_USE66TMAPae0UB' }
      let!(:gateway_customer) do
        Spree::GatewayCustomer.create!(
          customer: customer,
          profile_id: saved_customer_id,
          payment_method: gateway
        )
      end

      it 'reuses the saved customer for the setup session' do
        VCR.use_cassette('create_payment_setup_session_existing_customer') do
          expect { subject }.to_not change(gateway.gateway_customers, :count)
          expect(subject).to be_persisted
          expect(subject.external_data['customer_id']).to eq(saved_customer_id)
        end
      end
    end

    context 'when external_data is provided' do
      subject { gateway.create_payment_setup_session(customer: customer, external_data: { 'foo' => 'bar' }) }

      it 'merges the provided data into external_data' do
        VCR.use_cassette('create_payment_setup_session') do
          expect(subject.external_data).to include('foo' => 'bar')
          expect(subject.external_data).to include('customer_id', 'ephemeral_key_secret')
        end
      end
    end
  end

  describe '#complete_payment_setup_session' do
    subject { gateway.complete_payment_setup_session(setup_session: setup_session) }

    let(:customer) { spree_customers(:jane) }
    let!(:gateway_customer) do
      Spree::GatewayCustomer.create!(
        customer: customer,
        payment_method: gateway,
        profile_id: 'cus_test'
      )
    end
    let(:setup_session) do
      Spree::PaymentSetupSessions::Stripe.create!(
        customer: customer,
        payment_method: gateway,
        external_id: 'seti_test_xyz',
        external_client_secret: 'seti_test_xyz_secret',
        external_data: { 'customer_id' => 'cus_test' }
      )
    end

    let(:stripe_payment_method) do
      Stripe::StripeObject.construct_from(
        id: 'pm_card_visa',
        type: 'card',
        billing_details: { name: 'Jane Doe' },
        card: {
          brand: 'visa',
          last4: '4242',
          exp_month: 12,
          exp_year: 2030,
          fingerprint: 'FZqjhq46SWprIY8i',
          checks: nil,
          wallet: nil
        }
      )
    end

    context 'when the SetupIntent succeeded' do
      let(:stripe_setup_intent) do
        Stripe::StripeObject.construct_from(
          id: 'seti_test_xyz',
          status: 'succeeded',
          payment_method: stripe_payment_method
        )
      end

      before do
        allow(gateway).to receive(:retrieve_setup_intent).with('seti_test_xyz').and_return(stripe_setup_intent)
      end

      it 'creates a payment source and completes the session' do
        expect { subject }.to change(Spree::CreditCard, :count).by(1)

        setup_session.reload
        expect(setup_session.status).to eq('completed')
        expect(setup_session.payment_source).to be_a(Spree::CreditCard)
        expect(setup_session.payment_source.gateway_payment_profile_id).to eq('pm_card_visa')
        expect(setup_session.payment_source.customer).to eq(customer)
      end
    end

    context 'when the SetupIntent has not succeeded' do
      let(:stripe_setup_intent) do
        Stripe::StripeObject.construct_from(
          id: 'seti_test_xyz',
          status: 'requires_payment_method',
          payment_method: nil
        )
      end

      before do
        allow(gateway).to receive(:retrieve_setup_intent).with('seti_test_xyz').and_return(stripe_setup_intent)
      end

      it 'fails the session without creating a source' do
        expect(SpreeStripe::CreateSource).not_to receive(:new)
        expect { subject }.not_to change(Spree::CreditCard, :count)

        setup_session.reload
        expect(setup_session.status).to eq('failed')
        expect(setup_session.payment_source).to be_nil
      end
    end
  end

  describe '#parse_webhook_event' do
    subject(:result) { gateway.parse_webhook_event(raw_body, headers) }

    let(:order) { spree_orders(:draft) }
    let(:raw_body) { '{"id": "evt_test"}' }
    let(:headers) { { 'HTTP_STRIPE_SIGNATURE' => 'sig_test' } }

    let!(:payment_session) do
      Spree::PaymentSessions::Stripe.create!(
        order: order,
        payment_method: gateway,
        amount: order.total,
        currency: 'USD',
        external_id: 'pi_webhook_999'
      )
    end

    let(:stripe_event) do
      Stripe::StripeObject.construct_from(
        type: 'payment_intent.amount_capturable_updated',
        data: { object: { id: 'pi_webhook_999', amount: SpreeStripe::Units.to_stripe(payment_session.amount, 'USD'), currency: 'usd' } }
      )
    end

    context 'when the signature is valid' do
      before do
        allow(Stripe::Webhook).to receive(:construct_event).and_return(stripe_event)
      end

      let(:gateway) do
        SpreeStripe::Gateway.create!(
          name: 'Stripe 4',
          preferences: { publishable_key: ENV.fetch('STRIPE_PUBLISHABLE_KEY', 'pk_test_1234567890'),
                         secret_key: ENV.fetch('STRIPE_SECRET_KEY', 'sk_test_1234567890'), webhook_endpoint_id: 'we_test_1234567890',
                         webhook_signing_secret: 'whsec_test_1234567890' },
          store: store
        )
      end

      it 'verifies the signature against the gateway preference' do
        expect(Stripe::Webhook).to receive(:construct_event).with(raw_body, 'sig_test', 'whsec_test_1234567890')

        expect(result[:action]).to eq(:authorized)
        expect(result[:payment_session]).to eq(payment_session)
      end
    end

    context 'when the signature does not verify against any known secret' do
      let(:gateway) do
        SpreeStripe::Gateway.create!(
          name: 'Stripe 5',
          preferences: { publishable_key: ENV.fetch('STRIPE_PUBLISHABLE_KEY', 'pk_test_1234567890'),
                         secret_key: ENV.fetch('STRIPE_SECRET_KEY', 'sk_test_1234567890'), webhook_endpoint_id: 'we_test_1234567890',
                         webhook_signing_secret: 'whsec_test_1234567890' },
          store: store
        )
      end

      before do
        allow(Stripe::Webhook).to receive(:construct_event).and_raise(Stripe::SignatureVerificationError.new('bad', 'sig_test'))
      end

      it 'raises a WebhookSignatureError' do
        expect { result }.to raise_error(Spree::PaymentMethod::WebhookSignatureError)
      end
    end

    # construct_event parses the body before verifying it, so malformed input
    # never reaches the signature check — it must still be rejected, not
    # acknowledged as a server error.
    context 'when the payload is not valid JSON' do
      let(:gateway) do
        SpreeStripe::Gateway.create!(
          name: 'Stripe 6',
          preferences: { publishable_key: ENV.fetch('STRIPE_PUBLISHABLE_KEY', 'pk_test_1234567890'),
                         secret_key: ENV.fetch('STRIPE_SECRET_KEY', 'sk_test_1234567890'), webhook_endpoint_id: 'we_test_1234567890',
                         webhook_signing_secret: 'whsec_test_1234567890' },
          store: store
        )
      end

      before do
        allow(Stripe::Webhook).to receive(:construct_event).and_raise(JSON::ParserError.new('unexpected token'))
      end

      it 'raises a WebhookSignatureError' do
        expect { result }.to raise_error(Spree::PaymentMethod::WebhookSignatureError, /Malformed/)
      end
    end
  end

  # Two endpoints, registered independently: the payment one for the
  # marketplace's own charges, the Connect one for events originating inside
  # sellers' accounts. Each holds its own signing secret, and each secret is
  # the guard against registering that endpoint twice.
  describe 'webhook endpoint registration' do
    it 'enqueues the payment registration job on create' do
      expect { gateway }.to have_enqueued_job(SpreeStripe::CreateWebhookEndpointJob).
        with(anything, connect: false).exactly(:once)
    end

    it 'enqueues the Connect registration job on create' do
      expect { gateway }.to have_enqueued_job(SpreeStripe::CreateWebhookEndpointJob).
        with(anything, connect: true).exactly(:once)
    end

    # Both endpoints are enqueued on create, so registration storing its
    # result must not enqueue a third.
    it 'does not enqueue anything when the registration job stores its result' do
      gateway

      allow(Stripe::WebhookEndpoint).to receive(:list).and_return({ data: [] })
      allow(Stripe::WebhookEndpoint).to receive(:create).
        and_return({ id: 'we_test_1234567890', secret: 'whsec_test_1234567890' })

      expect { SpreeStripe::CreateWebhookEndpointJob.perform_now(gateway.id, connect: false) }.
        not_to have_enqueued_job(SpreeStripe::CreateWebhookEndpointJob)
    end

    context 'when the payment signing secret is already stored' do
      it 'does not register the payment endpoint again' do
        expect do
          SpreeStripe::Gateway.create!(
            name: 'Stripe 7',
            preferences: { publishable_key: ENV.fetch('STRIPE_PUBLISHABLE_KEY', 'pk_test_1234567890'),
                           secret_key: ENV.fetch('STRIPE_SECRET_KEY', 'sk_test_1234567890'), webhook_endpoint_id: 'we_test_1234567890',
                           webhook_signing_secret: 'whsec_test_1234567890' },
            store: store
          )
        end.not_to have_enqueued_job(SpreeStripe::CreateWebhookEndpointJob).with(anything, connect: false)
      end

      # The Connect endpoint has its own secret, so it is still outstanding.
      it 'still registers the Connect endpoint' do
        expect do
          SpreeStripe::Gateway.create!(
            name: 'Stripe 8',
            preferences: { publishable_key: ENV.fetch('STRIPE_PUBLISHABLE_KEY', 'pk_test_1234567890'),
                           secret_key: ENV.fetch('STRIPE_SECRET_KEY', 'sk_test_1234567890'), webhook_endpoint_id: 'we_test_1234567890',
                           webhook_signing_secret: 'whsec_test_1234567890' },
            store: store
          )
        end.to have_enqueued_job(SpreeStripe::CreateWebhookEndpointJob).with(anything, connect: true)
      end

      it 'leaves it alone on an unrelated save' do
        stored = SpreeStripe::Gateway.create!(
          name: 'Stripe 9',
          preferences: { publishable_key: ENV.fetch('STRIPE_PUBLISHABLE_KEY', 'pk_test_1234567890'),
                         secret_key: ENV.fetch('STRIPE_SECRET_KEY', 'sk_test_1234567890'), webhook_endpoint_id: 'we_test_1234567890',
                         webhook_signing_secret: 'whsec_test_1234567890' },
          store: store
        )

        expect { stored.update!(name: 'Stripe renamed') }.
          not_to have_enqueued_job(SpreeStripe::CreateWebhookEndpointJob).with(anything, connect: false)
      end

      # A rotated key points at an account that has never seen this endpoint.
      it 'registers again when the secret key is rotated' do
        stored = SpreeStripe::Gateway.create!(
          name: 'Stripe 10',
          preferences: { publishable_key: ENV.fetch('STRIPE_PUBLISHABLE_KEY', 'pk_test_1234567890'),
                         secret_key: ENV.fetch('STRIPE_SECRET_KEY', 'sk_test_1234567890'), webhook_endpoint_id: 'we_test_1234567890',
                         webhook_signing_secret: 'whsec_test_1234567890' },
          store: store
        )

        expect { stored.update!(preferred_secret_key: 'sk_test_rotated') }.
          to have_enqueued_job(SpreeStripe::CreateWebhookEndpointJob).with(anything, connect: false)
      end
    end
  end
  # Stripe issues these when Spree registers an endpoint, and only reveals a
  # signing secret at creation. An operator has nothing to type, and a value
  # typed over one would break the signature check it exists to satisfy.
  describe 'the credentials an operator supplies' do
    it 'asks for the two keys only' do
      keys = described_class.serialized_preference_schema.map { |field| field[:key] }

      expect(keys).to contain_exactly(:publishable_key, :secret_key)
    end
  end

  describe 'the publishable key' do
    it 'is public, so the storefront can load Stripe.js with this account' do
      expect(gateway.public_preferences).to eq(publishable_key: gateway.preferred_publishable_key)
      expect(gateway.serialized_preferences.with_indifferent_access[:publishable_key]).to eq(gateway.preferred_publishable_key)
    end

    # Before 6.1 the key was stored with the secrets.
    it 'is read from the secrets until the next save moves it across' do
      gateway.update_columns(preferences: gateway.preferences.except('publishable_key'),
                             secret_preferences: { 'secret_key' => 'sk_test_1', 'publishable_key' => 'pk_test_legacy' })
      legacy = described_class.find(gateway.id)

      expect(legacy.preferred_publishable_key).to eq('pk_test_legacy')
      expect(legacy.serialized_preferences.with_indifferent_access[:publishable_key]).to eq('pk_test_legacy')

      legacy.save!
      legacy.reload
      expect(legacy.preferences['publishable_key']).to eq('pk_test_legacy')
      expect(legacy.secret_preferences).not_to have_key('publishable_key')
      expect(legacy.preferred_secret_key).to eq('sk_test_1')
    end

    it 'is not brought back from the secrets once cleared' do
      gateway.update_columns(preferences: gateway.preferences.except('publishable_key'),
                             secret_preferences: { 'secret_key' => 'sk_test_1', 'publishable_key' => 'pk_test_legacy' })
      legacy = described_class.find(gateway.id)
      legacy.assign_preferences({ 'publishable_key' => '' })

      expect(legacy).not_to be_valid
      expect(legacy.errors[:preferred_publishable_key]).to be_present
    end
  end

  describe 'running two accounts' do
    let!(:gateway) do
      SpreeStripe::Gateway.create!(
        preferences: { publishable_key: ENV.fetch('STRIPE_PUBLISHABLE_KEY', 'pk_test_1234567890'),
                       secret_key: ENV.fetch('STRIPE_SECRET_KEY', 'sk_test_1234567890') },
        store: store,
        name: 'Stripe US'
      )
    end

    it 'allows a second active account while sellers are not paid through Connect' do
      expect(SpreeStripe::Gateway.new(
               preferences: { publishable_key: ENV.fetch('STRIPE_PUBLISHABLE_KEY', 'pk_test_1234567890'),
                              secret_key: ENV.fetch('STRIPE_SECRET_KEY', 'sk_test_1234567890') },
               store: store,
               name: 'Stripe EU'
             )).to be_valid
    end

    context 'while sellers are paid through Stripe Connect' do
      let(:connect_store) { spree_stores(:other) }
      let!(:gateway) do
        SpreeStripe::Gateway.create!(
          preferences: { publishable_key: ENV.fetch('STRIPE_PUBLISHABLE_KEY', 'pk_test_1234567890'),
                         secret_key: ENV.fetch('STRIPE_SECRET_KEY', 'sk_test_1234567890') },
          store: connect_store,
          name: 'Stripe US'
        )
      end

      before { connect_store.update!(preferred_payout_provider: 'SpreeStripe::PayoutProvider') }

      it 'refuses to activate a second account, naming the active one' do
        second = SpreeStripe::Gateway.new(
          preferences: { publishable_key: ENV.fetch('STRIPE_PUBLISHABLE_KEY', 'pk_test_1234567890'),
                         secret_key: ENV.fetch('STRIPE_SECRET_KEY', 'sk_test_1234567890') },
          store: connect_store,
          name: 'Stripe EU'
        )

        expect(second).not_to be_valid
        expect(second.errors.full_messages.join).to include('Stripe US')
        expect(SpreeStripe::Gateway.new(
                 preferences: { publishable_key: ENV.fetch('STRIPE_PUBLISHABLE_KEY', 'pk_test_1234567890'),
                                secret_key: ENV.fetch('STRIPE_SECRET_KEY', 'sk_test_1234567890') },
                 store: connect_store,
                 name: 'Stripe EU',
                 active: false
               )).to be_valid
      end

      it 'refuses to reactivate a second account' do
        second = SpreeStripe::Gateway.create!(
          preferences: { publishable_key: ENV.fetch('STRIPE_PUBLISHABLE_KEY', 'pk_test_1234567890'),
                         secret_key: ENV.fetch('STRIPE_SECRET_KEY', 'sk_test_1234567890') },
          store: connect_store,
          name: 'Stripe EU',
          active: false
        )

        expect(second.update(active: true)).to be(false)
      end

      it 'refuses to move an active account into the store' do
        other_store_account = SpreeStripe::Gateway.create!(
          preferences: { publishable_key: ENV.fetch('STRIPE_PUBLISHABLE_KEY', 'pk_test_1234567890'),
                         secret_key: ENV.fetch('STRIPE_SECRET_KEY', 'sk_test_1234567890') },
          store: Spree::Store.create!(name: 'Other Store 1', code: 'other-1', url: 'other1.example.com', mail_from_address: 'no-reply@example.com',
                                      default_currency: 'USD', supported_currencies: 'USD,EUR,GBP'),
          name: 'Stripe Other'
        )

        expect(other_store_account.update(store: connect_store)).to be(false)
      end

      it 'still saves an account that was already active beside another' do
        second = SpreeStripe::Gateway.create!(
          preferences: { publishable_key: ENV.fetch('STRIPE_PUBLISHABLE_KEY', 'pk_test_1234567890'),
                         secret_key: ENV.fetch('STRIPE_SECRET_KEY', 'sk_test_1234567890') },
          store: connect_store,
          name: 'Stripe EU',
          active: false
        )
        second.update_columns(active: true)

        expect(gateway.reload.update(name: 'Stripe US (renamed)')).to be(true)
      end

      it 'stops the store switching to Connect while two accounts are active' do
        connect_store.update!(preferred_payout_provider: nil)
        SpreeStripe::Gateway.create!(
          preferences: { publishable_key: ENV.fetch('STRIPE_PUBLISHABLE_KEY', 'pk_test_1234567890'),
                         secret_key: ENV.fetch('STRIPE_SECRET_KEY', 'sk_test_1234567890') },
          store: connect_store,
          name: 'Stripe EU'
        )

        connect_store.preferred_payout_provider = 'SpreeStripe::PayoutProvider'
        expect(connect_store).not_to be_valid
        expect(connect_store.errors[:preferred_payout_provider]).to be_present
      end
    end
  end
end
