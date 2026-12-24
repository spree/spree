require 'spec_helper'

RSpec.describe Spree::Payments::Capture do
  use_record_fixtures

  let(:store) { @default_store }
  let(:order) { order_owing(45.75) }
  let(:gateway) do
    gateway = store.payment_methods.create!(type: 'Spree::Gateway::Bogus', active: true)
    allow(gateway).to receive_messages(source_required: true)
    gateway
  end
  let(:card) do
    Spree::CreditCard.create!(
      payment_method: spree_payment_methods(:credit_card),
      name: 'Spree Commerce',
      number: '4111111111111111',
      month: 12,
      year: 1.year.from_now.year,
      verification_value: 123,
      cc_type: 'visa'
    )
  end
  let(:payment) do
    Spree::Payment.create!(
      order: order,
      payment_method: gateway,
      source: card,
      status: 'pending',
      amount: 45.75,
      response_code: '123'
    )
  end
  let(:success_response) do
    Spree::PaymentResponse.new(true, nil, {}, authorization: '123')
  end
  let(:failed_response) { Spree::PaymentResponse.new(false, 'card declined') }

  def order_owing(total)
    spree_orders(:empty).tap { |order| order.update!(total: total) }
  end

  def money(amount, currency = 'USD')
    Spree::Money.new(BigDecimal(amount.to_s), currency: currency)
  end

  before { Spree.hooks.clear! }
  after { Spree.hooks.clear! }

  # Staff added the payment with a saved card to an order already placed:
  # nothing has sent it to the gateway yet.
  describe 'capturing a payment the gateway has never seen' do
    let(:gateway) { store.payment_methods.create!(type: 'Spree::Gateway::Bogus', active: true) }
    let(:card) do
      Spree::CreditCard.create!(
        name: 'Spree Commerce',
        number: '4111111111111111',
        month: 12,
        year: 1.year.from_now.year,
        verification_value: 123,
        cc_type: 'visa',
        payment_method: gateway,
        gateway_customer_profile_id: 'BGS-saved'
      )
    end
    let(:payment) do
      Spree::Payment.create!(
        order: order,
        payment_method: gateway,
        source: card,
        status: 'checkout',
        amount: 45.75,
        response_code: nil
      )
    end

    it 'charges it at the gateway first' do
      result = described_class.call(payment: payment.reload)

      expect(result).to be_success
      expect(payment.reload).to be_completed
      expect(payment.response_code).to start_with('BGS-')
      expect(payment.capture_events.sum(:amount)).to eq(45.75)
    end

    it 'records a refused charge as failed, and lets it be retried' do
      card.update_columns(gateway_customer_profile_id: 'declined')

      # Reloaded, as a request loads it: a card's number is never stored.
      result = described_class.call(payment: payment.reload)

      expect(result).to be_failure
      expect(payment.reload).to be_failed

      card.update_columns(gateway_customer_profile_id: 'BGS-saved')
      expect(described_class.call(payment: payment.reload)).to be_success
      expect(payment.reload).to be_completed
    end

    it 'charges a declined payment again even when the gateway kept its own reference on it' do
      payment.update_columns(status: 'failed', response_code: 'intent_declined')

      expect(described_class.call(payment: payment.reload)).to be_success
      expect(payment.reload).to be_completed
      expect(payment.response_code).to start_with('BGS-')
    end

    it 'does not charge again a declined payment a method cannot charge with no buyer present' do
      payment.update_columns(status: 'failed', response_code: 'intent_declined')
      allow_any_instance_of(Spree::Gateway::Bogus).to receive(:unattended_payments_supported?).and_return(false)
      expect_any_instance_of(Spree::Gateway::Bogus).not_to receive(:authorize)

      described_class.call(payment: payment.reload)
    end
  end

  describe 'a capture the gateway refuses' do
    it 'records the refusal, so the next capture asks the same authorization again' do
      allow(gateway).to receive(:capture).and_return(failed_response)

      expect(described_class.call(payment: payment)).to be_failure
      expect(payment.reload).to be_failed
      expect(payment.capture_events.sole).to have_attributes(status: 'failed', amount: 45.75)
      expect(payment.gateway_processing_error_messages).to eq(['card declined'])

      allow_any_instance_of(Spree::Gateway::Bogus).to receive(:capture).and_return(success_response)
      expect_any_instance_of(Spree::Gateway::Bogus).not_to receive(:authorize)

      expect(described_class.call(payment: payment.reload)).to be_success
      expect(payment.reload).to be_completed
      expect(payment.capture_events.completed.sum(:amount)).to eq(45.75)
    end

    it 'records nothing when the outcome is unknown' do
      allow(gateway).to receive(:capture).and_raise(Spree::Core::AmbiguousGatewayError, 'no answer')

      expect(described_class.call(payment: payment)).to be_failure
      expect(payment.capture_events).to be_empty
      expect(payment.reload).to be_processing
      expect(payment.gateway_processing_error_messages).to be_empty
    end

    it 'fails the payment when the gateway raises its refusal instead of answering it' do
      allow(gateway).to receive(:capture).and_raise(Spree::Core::GatewayError, 'Original pspReference required')

      expect(described_class.call(payment: payment)).to be_failure
      expect(payment.reload).to be_failed
      expect(payment.can_capture?).to be(true)
      expect(payment.gateway_processing_error_messages).to eq(['Original pspReference required'])
    end

    it 'does not record an unreachable gateway as a refusal' do
      allow(gateway).to receive(:capture).and_raise(Spree::PaymentConnectionError, 'timeout')

      expect(described_class.call(payment: payment)).to be_failure
      expect(payment.reload).to be_failed
      expect(payment.gateway_processing_error_messages).to be_empty
    end
  end

  describe 'capturing in full a payment never authorized, on a method that captures at checkout' do
    let(:gateway) { store.payment_methods.create!(type: 'Spree::Gateway::Bogus', active: true) }
    let(:card) do
      Spree::CreditCard.create!(
        name: 'Spree Commerce',
        number: '4111111111111111',
        month: 12,
        year: 1.year.from_now.year,
        verification_value: 123,
        cc_type: 'visa',
        payment_method: gateway,
        gateway_customer_profile_id: 'BGS-saved'
      )
    end
    let(:payment) do
      Spree::Payment.create!(
        order: order,
        payment_method: gateway,
        source: card,
        status: 'failed',
        amount: 45.75,
        response_code: nil
      )
    end

    before { allow_any_instance_of(Spree::Gateway::Bogus).to receive(:capture_at_checkout?).and_return(true) }

    it 'charges it in one call, as checkout would' do
      expect_any_instance_of(Spree::Gateway::Bogus).to receive(:purchase).and_call_original
      expect_any_instance_of(Spree::Gateway::Bogus).not_to receive(:capture)

      expect(described_class.call(payment: payment.reload)).to be_success
      expect(payment.reload).to be_completed
      expect(payment.capture_events.completed.sum(:amount)).to eq(45.75)
    end

    it 'authorizes it first for a partial capture' do
      expect_any_instance_of(Spree::Gateway::Bogus).not_to receive(:purchase)

      expect(described_class.call(payment: payment.reload, amount: BigDecimal('20'))).to be_success
      expect(payment.reload).to be_completed
      expect(payment.capture_events.completed.sum(:amount)).to eq(20)
    end
  end

  describe 'capturing' do
    it 'captures at the gateway, records the capture event and publishes' do
      expect(gateway).to receive(:capture).with(money('45.75'), '123', anything).and_return(success_response)
      expect(payment).to receive(:publish_event).with('payment.completed')
      expect(payment).to receive(:publish_event).with('payment.captured')

      result = described_class.call(payment: payment)

      expect(result).to be_success
      expect(payment.reload).to be_completed
      expect(payment.capture_events.sum(:amount)).to eq(45.75)
    end

    it 'splits a partial capture into a pending remainder and re-authorizes it' do
      expect(gateway).to receive(:capture).with(money('10'), '123', anything).and_return(success_response)
      expect(gateway).to receive(:authorize)
        .and_return(Spree::PaymentResponse.new(true, nil, {}, authorization: '456'))

      result = described_class.call(payment: payment, amount: BigDecimal('10'))

      expect(result).to be_success
      expect(payment.reload).to be_completed
      expect(payment.amount).to eq(10.00)

      remainder = order.payments.pending.last
      expect(remainder.amount).to eq(35.75)
    end

    it 'charges the remainder of a merchant-initiated payment as merchant-initiated' do
      payment.update_columns(initiator: 'merchant')
      allow(gateway).to receive(:capture).and_return(success_response)
      remainder_authorized = Spree::PaymentResponse.new(true, nil, {}, authorization: '456')
      expect(gateway).to receive(:authorize).with(anything, anything, hash_including(initiator: :merchant)).and_return(remainder_authorized)

      described_class.call(payment: payment, amount: BigDecimal('10'))

      expect(order.payments.pending.last.initiator).to eq('merchant')
    end

    it 'keeps the capture when the method can no longer charge the remainder unattended' do
      payment.update_columns(initiator: 'merchant')
      allow(gateway).to receive_messages(capture: success_response, unattended_payments_supported?: false)
      expect(gateway).not_to receive(:authorize)

      described_class.call(payment: payment, amount: BigDecimal('10'))

      expect(payment.reload).to be_completed
      expect(payment.amount).to eq(10.00)
      expect(payment.capture_events.sum(:amount)).to eq(10.00)
      expect(order.payments.pending.last).to have_attributes(amount: 35.75, initiator: 'merchant')
    end

    it 'records no failure kind when a capture fails' do
      allow(gateway).to receive(:capture).and_return(failed_response)

      described_class.call(payment: payment)

      expect(payment.reload.failure_kind).to be_nil
    end

    it "rounds a computed capture to the currency's decimals before recording it" do
      expect(gateway).to receive(:capture).with(money('10.04'), '123', anything).and_return(success_response)
      allow(gateway).to receive(:authorize).and_return(Spree::PaymentResponse.new(true, nil, {}, authorization: '456'))

      described_class.call(payment: payment, amount: BigDecimal('10.0375'))

      expect(payment.capture_events.sum(:amount)).to eq(BigDecimal('10.04'))
    end

    it 'refuses a capture of nothing' do
      expect(gateway).not_to receive(:capture)

      result = described_class.call(payment: payment, amount: BigDecimal('0'))

      expect(result).to be_failure
      expect(result.error.value).to eq(:capture_amount_not_positive)
    end

    it 'refuses a zero-amount payment captured with no amount' do
      payment.update_columns(amount: 0)
      expect(gateway).not_to receive(:capture)

      result = described_class.call(payment: payment)

      expect(result).to be_failure
      expect(result.error.value).to eq(:capture_amount_not_positive)
    end

    it 'refuses to capture more than the payment amount' do
      expect(gateway).not_to receive(:capture)

      result = described_class.call(payment: payment, amount: BigDecimal('100'))

      expect(result).to be_failure
      expect(result.error.value).to eq(:capture_exceeds_payment_amount)
      expect(payment.reload).to be_pending
    end

    context 'when the order owes less than the payment authorized' do
      # The payment was authorized at the old total; the order has since come down.
      before do
        payment
        order.update_columns(total: BigDecimal('30.25'))
      end

      it 'carries only what is still owed to the remainder of a partial capture' do
        expect(gateway).to receive(:capture).with(money('10'), '123', anything).and_return(success_response)
        expect(gateway).to receive(:authorize).and_return(Spree::PaymentResponse.new(true, nil, {}, authorization: '456'))

        described_class.call(payment: payment, amount: BigDecimal('10'))

        expect(order.payments.pending.sole.amount).to eq(BigDecimal('20.25'))
      end

      it 'carries nothing another pending payment already holds' do
        Spree::Payment.create!(
          response_code: 'BGS-4',
          order: order,
          payment_method: gateway,
          source: card,
          status: 'pending',
          amount: BigDecimal('20.25')
        )
        expect(gateway).to receive(:capture).with(money('10'), '123', anything).and_return(success_response)
        expect(gateway).not_to receive(:authorize)

        described_class.call(payment: payment, amount: BigDecimal('10'))

        expect(order.payments.pending.sum(:amount)).to eq(BigDecimal('20.25'))
      end

      it 'counts a capture another payment is waiting on its provider to confirm as collected' do
        other = Spree::Payment.create!(
          response_code: 'BGS-5',
          order: order,
          payment_method: gateway,
          source: card,
          status: 'requested',
          amount: BigDecimal('10')
        )
        other.capture_events.create!(amount: BigDecimal('10'), status: 'requested')
        expect(gateway).to receive(:capture).with(money('20.25'), '123', anything).and_return(success_response)

        described_class.call(payment: payment)

        expect(payment.reload.captured_amount).to eq(BigDecimal('20.25'))
      end
    end

    context 'with exact amounts' do
      %w[0.29 1.15 1234567.89].each do |amount|
        it "records a capture of #{amount} to the cent" do
          payment.update_columns(amount: BigDecimal(amount))
          order.update_columns(total: BigDecimal(amount))
          expect(gateway).to receive(:capture).with(money(amount), '123', anything).and_return(success_response)

          described_class.call(payment: payment)

          expect(payment.reload.captured_amount).to eq(BigDecimal(amount))
        end
      end

      it 'records a yen capture in yen and hands the gateway yen' do
        payment.update_columns(amount: BigDecimal('1000'))
        order.update_columns(currency: 'JPY', total: BigDecimal('1000'))
        expect(gateway).to receive(:capture).with(money('1000', 'JPY'), '123', anything).and_return(success_response)

        expect(described_class.call(payment: payment)).to be_success

        expect(payment.reload.captured_amount).to eq(BigDecimal('1000'))
        expect(payment.amount).to eq(BigDecimal('1000'))
      end

      it 'records a dinar capture to the thousandth' do
        payment.update_columns(amount: BigDecimal('1.5'))
        order.update_columns(currency: 'KWD', total: BigDecimal('1.5'))
        expect(gateway).to receive(:capture).with(money('1.5', 'KWD'), '123', anything).and_return(success_response)

        described_class.call(payment: payment)

        expect(payment.reload.captured_amount).to eq(BigDecimal('1.5'))
      end

      it 'still reads an Integer amount as hundredths, with a deprecation warning' do
        expect(Spree::Deprecation).to receive(:warn).with(/Integer amount/)
        expect(gateway).to receive(:capture).with(money('10'), '123', anything).and_return(success_response)
        allow(gateway).to receive(:authorize).and_return(Spree::PaymentResponse.new(true, nil, {}, authorization: '456'))

        described_class.call(payment: payment, amount: 1000)
      end
    end

    it 'is a no-op for an already-captured payment' do
      completed = Spree::Payment.create!(
        order: spree_orders(:placed),
        amount: 45.75,
        response_code: 'BGS-6',
        payment_method: gateway,
        source: card,
        status: 'completed'
      )
      expect(gateway).not_to receive(:capture)

      expect(described_class.call(payment: completed)).to be_success
    end

    it 'retries a failed capture — a failure can be a transient gateway outage' do
      payment.update_column(:status, 'failed')
      Spree::PaymentCaptureEvent.create!(payment: payment, amount: 10, status: 'failed')
      expect(gateway).to receive(:capture).with(money('45.75'), '123', anything).and_return(success_response)

      result = described_class.call(payment: payment)

      expect(result).to be_success
      expect(payment.reload).to be_completed
      expect(payment.capture_events.completed.sum(:amount)).to eq(45.75)
    end

    it 'retries a failed capture on a method that only captures pending payments' do
      payment.update_column(:status, 'failed')
      Spree::PaymentCaptureEvent.create!(payment: payment, amount: 10, status: 'failed')
      allow(gateway).to receive(:can_capture?) { |captured| captured.pending? || captured.checkout? }
      expect(gateway).to receive(:capture).and_return(success_response)

      expect(described_class.call(payment: payment)).to be_success
      expect(payment.reload).to be_completed
    end

    it 'fails without calling the gateway when the payment cannot be captured' do
      voided = Spree::Payment.create!(
        order: spree_orders(:placed),
        amount: 45.75,
        response_code: 'BGS-7',
        payment_method: gateway,
        source: card,
        status: 'void'
      )
      expect(gateway).not_to receive(:capture)

      result = described_class.call(payment: voided)

      expect(result).to be_failure
      expect(result.error.value).to eq(:payment_not_capturable)
    end

    it 'fails without calling the gateway when the payment method refuses the capture' do
      allow(gateway).to receive(:can_capture?).with(payment).and_return(false)
      expect(gateway).not_to receive(:capture)

      result = described_class.call(payment: payment)

      expect(result).to be_failure
      expect(result.error.value).to eq(:payment_not_capturable)
      expect(payment.reload).to be_pending
    end

    it 'records the failure and surfaces a gateway decline as a failure result' do
      allow(gateway).to receive(:capture).and_return(failed_response)

      result = described_class.call(payment: payment)

      expect(result).to be_failure
      expect(result.error.value).to eq('card declined')
      expect(payment.reload).to be_failed
      expect(payment.capture_events.sole).to be_failed
    end
  end

  describe 'an order carrying other payments' do
    let(:order) { order_owing(49.99) }
    let(:payment) do
      Spree::Payment.create!(
        order: order,
        payment_method: gateway,
        source: card,
        status: 'pending',
        amount: 40,
        response_code: '123'
      )
    end

    before do
      Spree::Payment.create!(
        response_code: 'BGS-4',
        order: order,
        payment_method: gateway,
        source: Spree::CreditCard.create!(payment_method: spree_payment_methods(:credit_card), name: 'Spree Commerce', number: '4111111111111111',
                                          month: 12, year: 1.year.from_now.year, verification_value: 123, cc_type: 'visa'),
        status: 'completed',
        amount: 40
      )
    end

    it 'refuses an amount larger than the order still owes' do
      expect(gateway).not_to receive(:capture)

      result = described_class.call(payment: payment, amount: BigDecimal('40'))

      expect(result).to be_failure
      expect(result.error.value).to eq(I18n.t('spree.capture_exceeds_amount_owed', amount: money('9.99').to_s))
      expect(payment.reload).to be_pending
    end

    it 'captures only what the order still owes when no amount is given, and releases the rest' do
      expect(gateway).to receive(:capture).with(money('9.99'), '123', anything).and_return(success_response)

      result = described_class.call(payment: payment)

      expect(result).to be_success
      expect(payment.reload).to be_completed
      expect(payment.amount).to eq(BigDecimal('9.99'))
      expect(payment.capture_events.sum(:amount)).to eq(BigDecimal('9.99'))
      expect(order.payments.where(status: %w[pending completed]).sum(:amount)).to eq(BigDecimal('49.99'))
    end

    it 'captures what is owed and releases the rest' do
      allow(gateway).to receive(:capture).and_return(success_response)

      result = described_class.call(payment: payment, amount: BigDecimal('9.99'))

      expect(result).to be_success
      expect(payment.reload.amount).to eq(BigDecimal('9.99'))
      expect(order.payments.where(status: %w[pending completed]).sum(:amount)).to eq(BigDecimal('49.99'))
    end
  end

  describe 'racing another capture on the same order' do
    let(:order) { order_owing(BigDecimal('49.99')) }
    let(:payment) do
      Spree::Payment.create!(
        order: order,
        payment_method: gateway,
        source: card,
        status: 'pending',
        amount: 40,
        response_code: '123'
      )
    end
    let!(:sibling) do
      Spree::Payment.create!(
        order: order,
        payment_method: gateway,
        source: Spree::CreditCard.create!(payment_method: spree_payment_methods(:credit_card), name: 'Spree Commerce', number: '4111111111111111',
                                          month: 12, year: 1.year.from_now.year, verification_value: 123, cc_type: 'visa'),
        status: 'pending',
        amount: 40,
        response_code: '456'
      )
    end

    it 'refuses once the other has claimed between the first check and this claim' do
      # The validate hook runs after the early owed check and before the
      # claim — the window another request's claim can land in.
      Spree.hooks.register('payments.capture.validate') { |_flow| sibling.update_columns(status: 'processing') }
      expect(gateway).not_to receive(:capture)

      result = described_class.call(payment: payment, amount: BigDecimal('40'))

      expect(result).to be_failure
      expect(result.error.value).to eq(I18n.t('spree.capture_exceeds_amount_owed', amount: money('9.99').to_s))
      expect(payment.reload).to be_pending
    end

    it 'captures only what the other leaves owing when no amount is given' do
      Spree.hooks.register('payments.capture.validate') { |_flow| sibling.update_columns(status: 'processing') }
      expect(gateway).to receive(:capture).with(money('9.99'), '123', anything).and_return(success_response)

      result = described_class.call(payment: payment)

      expect(result).to be_success
      expect(payment.reload.capture_events.sum(:amount)).to eq(BigDecimal('9.99'))
    end
  end

  describe 'a payment changed by another run after this capture read it' do
    let(:order) { order_owing(BigDecimal('49.99')) }
    let(:payment) do
      Spree::Payment.create!(
        order: order,
        payment_method: gateway,
        source: card,
        status: 'pending',
        amount: 40,
        response_code: '123'
      )
    end

    it 'captures the amount the row now holds when a processing run resized it' do
      # The validate hook runs after the early checks and before the claim.
      Spree.hooks.register('payments.capture.validate') { |_flow| Spree::Payment.find(payment.id).update_columns(amount: BigDecimal('9.99')) }
      expect(gateway).to receive(:capture).with(money('9.99'), '123', anything).and_return(success_response)

      result = described_class.call(payment: payment)

      expect(result).to be_success
      expect(payment.reload.amount).to eq(BigDecimal('9.99'))
      expect(payment.capture_events.sum(:amount)).to eq(BigDecimal('9.99'))
    end

    it 'refuses an explicit amount larger than what the row now holds' do
      Spree.hooks.register('payments.capture.validate') { |_flow| Spree::Payment.find(payment.id).update_columns(amount: BigDecimal('9.99')) }
      expect(gateway).not_to receive(:capture)

      result = described_class.call(payment: payment, amount: BigDecimal('40'))

      expect(result).to be_failure
      expect(result.error.value).to eq(I18n.t('spree.capture_exceeds_payment_amount'))
      expect(payment.reload).to be_pending
    end

    it 'reports success for a payment another request already captured, even past what is owed' do
      # The split-off rest of a partial capture, captured too: with this
      # payment completed, only 29.99 is owed beside it.
      Spree::Payment.create!(
        response_code: 'BGS-6',
        order: order,
        payment_method: gateway,
        source: Spree::CreditCard.create!(payment_method: spree_payment_methods(:credit_card), name: 'Spree Commerce', number: '4111111111111111',
                                          month: 12, year: 1.year.from_now.year, verification_value: 123, cc_type: 'visa'),
        status: 'completed',
        amount: BigDecimal('20')
      )
      Spree::Payment.find(payment.id).update_columns(status: 'completed')
      expect(gateway).not_to receive(:capture)

      result = described_class.call(payment: payment, amount: BigDecimal('40')) # stale: still reads pending

      expect(result).to be_success
      expect(payment.reload).to be_completed
    end
  end

  describe 'an authorization larger than the order now owes' do
    # Authorized for 100, then line items changed and the order total dropped
    # to 80: the dashboard's capture sends no amount.
    let(:order) { order_owing(BigDecimal('100')) }
    let(:payment) do
      Spree::Payment.create!(
        order: order,
        payment_method: gateway,
        source: card,
        status: 'pending',
        amount: 100,
        response_code: '123'
      )
    end

    before do
      payment
      order.update_columns(total: BigDecimal('80'))
    end

    it 'captures the 80 owed and releases the other 20' do
      expect(gateway).to receive(:capture).with(money('80'), '123', anything).and_return(success_response)

      result = described_class.call(payment: payment)

      expect(result).to be_success
      expect(payment.reload).to be_completed
      expect(payment.capture_events.sum(:amount)).to eq(BigDecimal('80'))
      remainder = order.payments.where.not(id: payment.id).sole
      expect(remainder.amount).to eq(BigDecimal('20'))
      expect(remainder).to be_void
    end

    it 'still refuses an explicit amount above what is owed' do
      expect(gateway).not_to receive(:capture)

      result = described_class.call(payment: payment, amount: BigDecimal('100'))

      expect(result).to be_failure
      expect(result.error.value).to eq(I18n.t('spree.capture_exceeds_amount_owed', amount: money('80').to_s))
    end

    it 'refuses when the order is already covered by another payment' do
      Spree::Payment.create!(
        response_code: 'BGS-7',
        order: order,
        payment_method: gateway,
        source: Spree::CreditCard.create!(payment_method: spree_payment_methods(:credit_card), name: 'Spree Commerce', number: '4111111111111111',
                                          month: 12, year: 1.year.from_now.year, verification_value: 123, cc_type: 'visa'),
        status: 'completed',
        amount: 80
      )
      expect(gateway).not_to receive(:capture)

      result = described_class.call(payment: payment)

      expect(result).to be_failure
      expect(result.error.value).to eq(I18n.t('spree.order_payment_already_covered'))
      expect(payment.reload).to be_pending
    end
  end

  describe 'a provider that answers later' do
    let(:payment) do
      Spree::Payment.create!(
        order: order,
        payment_method: gateway,
        source: card,
        status: 'pending',
        amount: BigDecimal('45.75'),
        response_code: 'BGS-123'
      )
    end

    before { gateway.update!(preferred_requested_mode: true) }

    it 'records a requested capture event and leaves the payment requested' do
      expect(payment).to receive(:publish_event).with('payment.capture_requested')
      expect(payment).not_to receive(:publish_event).with('payment.captured')

      result = described_class.call(payment: payment, amount: BigDecimal('10'))

      expect(result).to be_success
      expect(payment.reload).to be_requested
      expect(payment.requested_action).to eq('capture')
      event = payment.capture_events.sole
      expect(event).to have_attributes(status: 'requested', amount: 10)
      expect(event.transaction_id).to start_with('BGS-capture-')
    end

    it 'splits no remainder until the provider answers' do
      payment
      expect { described_class.call(payment: payment, amount: BigDecimal('10')) }.not_to(change { order.payments.count })
      expect(payment.reload.amount).to eq(BigDecimal('45.75'))
    end

    it 'does not reopen a payment another path moved while the provider answered' do
      allow(payment.payment_method).to receive(:capture).and_wrap_original do |original, *args|
        original.call(*args).tap { payment.update_columns(status: 'failed') }
      end

      described_class.call(payment: payment, amount: BigDecimal('10'))

      expect(payment.reload).to be_failed
      expect(payment.capture_events).to be_empty
    end

    it 'refuses a payment already waiting on its provider' do
      payment.update!(status: 'requested')

      result = described_class.call(payment: payment)

      expect(result).to be_failure
      expect(result.error.value).to eq(I18n.t('spree.payment_requested_awaiting_provider'))
    end
  end

  describe 'a provider that answers at once' do
    let(:payment) do
      Spree::Payment.create!(
        order: order,
        payment_method: gateway,
        source: card,
        status: 'pending',
        amount: BigDecimal('45.75'),
        response_code: 'BGS-123'
      )
    end

    it 'records a completed capture event' do
      described_class.call(payment: payment)

      expect(payment.reload).to be_completed
      expect(payment.capture_events.sole.read_attribute(:status)).to eq('completed')
    end
  end

  describe 'racing a concurrent settlement' do
    # The stale-instance race: the webhook settles the payment while an
    # admin's already-loaded copy still reads pending. The claim must
    # refuse, and the capture must succeed as a no-op — no gateway call,
    # no second capture event, no status regression.
    it 'reports success without touching the settled payment or the gateway' do
      Spree::Payment.find(payment.id).tap do |settled|
        settled.update_columns(status: 'completed')
        settled.capture_events.create!(amount: 45.75)
      end
      expect(gateway).not_to receive(:capture)

      result = described_class.call(payment: payment) # stale: still reads pending

      expect(result).to be_success
      expect(payment.reload).to be_completed
      expect(payment.capture_events.count).to eq(1)
    end

    it 'fails without calling the gateway when the payment died concurrently' do
      Spree::Payment.find(payment.id).update_columns(status: 'void')
      expect(gateway).not_to receive(:capture)

      result = described_class.call(payment: payment)

      expect(result).to be_failure
      expect(payment.reload).to be_void
    end
  end

  describe 'hooks' do
    it 'lets a validate handler veto the capture before the gateway is called' do
      expect(gateway).not_to receive(:capture)
      Spree.hooks.register('payments.capture.validate') { |flow| flow.reject!('on fraud hold') }

      result = described_class.call(payment: payment)

      expect(result).to be_failure
      expect(result.error.to_s).to eq('on fraud hold')
    end

    it 'runs after_capture once the gateway call succeeds' do
      allow(gateway).to receive(:capture).and_return(success_response)

      captured = false
      Spree.hooks.register('payments.capture.after_capture') { |_flow| captured = true }

      described_class.call(payment: payment)

      expect(captured).to be(true)
    end
  end

  it 'calls the gateway outside any transaction the workflow opened' do
    open_transactions = nil
    allow(gateway).to receive(:capture) do
      open_transactions = ApplicationRecord.connection.open_transactions
      success_response
    end

    baseline = ApplicationRecord.connection.open_transactions
    described_class.call(payment: payment)

    expect(open_transactions).to eq(baseline)
  end
end
