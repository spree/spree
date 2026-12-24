require 'spec_helper'

RSpec.describe Spree::Payments::Process do
  use_record_fixtures

  let(:store) { @default_store }
  let(:order) { spree_orders(:empty).tap { |order| order.update!(total: 45.75) } }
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
      status: 'checkout',
      amount: 45.75,
      response_code: nil
    )
  end
  let(:success_response) do
    Spree::PaymentResponse.new(true, nil, {}, authorization: '123')
  end

  before { Spree.hooks.clear! }
  after { Spree.hooks.clear! }

  describe 'choosing the verb' do
    it 'authorizes when the method does not capture at checkout' do
      allow(gateway).to receive(:capture_at_checkout?).and_return(false)
      expect(gateway).to receive(:authorize).and_return(success_response)

      expect(described_class.call(payment: payment)).to be_success
      expect(payment.reload).to be_pending
      expect(payment.capture_events.count).to eq(0)
    end

    it 'purchases when the method captures at checkout, recording the capture' do
      allow(gateway).to receive(:capture_at_checkout?).and_return(true)
      expect(gateway).to receive(:purchase).and_return(success_response)

      expect(described_class.call(payment: payment)).to be_success
      expect(payment.reload).to be_completed
      expect(payment.capture_events.sum(:amount)).to eq(45.75)
    end

    it "records a purchase's capture under the provider's reference when it gives one" do
      referenced = Spree::PaymentResponse.new(true, nil, {}, authorization: '123', reference: 'PSP123')
      allow(gateway).to receive(:purchase).and_return(referenced)

      described_class.call(payment: payment, action: :purchase)

      expect(payment.capture_events.sole).to have_attributes(status: 'completed', transaction_id: 'PSP123')
    end

    it 'leaves a purchase the provider answers by webhook waiting, as a capture request does' do
      requested = Spree::PaymentResponse.new(true, nil, {}, authorization: '123', requested: true, reference: 'CAP123')
      allow(gateway).to receive(:purchase).and_return(requested)
      expect(payment).to receive(:publish_event).with('payment.capture_requested')

      expect(described_class.call(payment: payment, action: :purchase)).to be_success

      expect(payment.reload).to be_requested
      expect(payment.capture_events.sole).to have_attributes(status: 'requested', transaction_id: 'CAP123')
    end

    it "does not reopen a payment the provider's webhook settled before the purchase was answered" do
      requested = Spree::PaymentResponse.new(true, nil, {}, authorization: '123', requested: true, reference: 'CAP123')
      allow(gateway).to receive(:purchase) do
        Spree::Payment.where(id: payment.id).update_all(status: 'completed')
        requested
      end
      expect(payment).not_to receive(:publish_event).with('payment.capture_requested')

      expect(described_class.call(payment: payment, action: :purchase)).to be_success

      expect(payment.reload).to be_completed
      expect(payment.capture_events).to be_empty
    end

    it "does not write a capture the provider's webhook already wrote while the purchase was being answered" do
      requested = Spree::PaymentResponse.new(true, nil, {}, authorization: '123', requested: true, reference: 'CAP123')
      allow(gateway).to receive(:purchase) do
        payment.capture_events.create!(amount: payment.amount, status: 'requested', transaction_id: 'CAP123')
        requested
      end

      expect(described_class.call(payment: payment, action: :purchase)).to be_success

      expect(payment.capture_events.sole).to have_attributes(status: 'requested', transaction_id: 'CAP123')
      expect(payment.reload).to be_processing
    end

    it 'lets the caller force a verb over the capture timing' do
      allow(gateway).to receive(:capture_at_checkout?).and_return(true)
      expect(gateway).to receive(:authorize).and_return(success_response)
      expect(gateway).not_to receive(:purchase)

      described_class.call(payment: payment, action: :authorize)

      expect(payment.reload).to be_pending
    end
  end

  describe 'recording why a charge failed' do
    it 'reads a kind core does not know as a decline' do
      response = double(success?: false, failure_kind: :fraud, outcome_unknown?: false, message: 'No', params: {})
      allow(gateway).to receive(:purchase).and_return(response)

      expect(described_class.call(payment: payment)).to be_failure
      expect(payment.reload).to be_failed
      expect(payment.failure_kind).to eq('declined')
    end

    it 'records no kind while the outcome is unknown' do
      allow(gateway).to receive(:purchase).and_raise(Spree::Core::AmbiguousGatewayError, 'No answer')

      described_class.call(payment: payment)

      expect(payment).to have_attributes(processing?: true, failure_kind: nil)
      expect(payment.reload.failure_kind).to be_nil
    end
  end

  describe 'a merchant-initiated payment' do
    it 'is refused before the gateway when its method cannot charge unattended' do
      payment.update_columns(initiator: 'merchant')
      allow(gateway).to receive(:unattended_payments_supported?).and_return(false)
      expect(gateway).not_to receive(:purchase)
      expect(gateway).not_to receive(:authorize)

      result = described_class.call(payment: payment)

      expect(result).to be_failure
      expect(result.error.value.to_s).to eq(I18n.t('spree.payment_method_cannot_charge_unattended'))
      expect(payment.reload).to be_checkout
    end

    it 'leaves a completed one alone when its method can no longer charge unattended' do
      payment.update_columns(initiator: 'merchant', status: 'completed')
      allow(gateway).to receive(:unattended_payments_supported?).and_return(false)

      expect(described_class.call(payment: payment)).to be_success
    end
  end

  describe 'preconditions' do
    it 'is a no-op for a payment already in flight' do
      payment.update_column(:status, 'processing')
      expect(gateway).not_to receive(:authorize)

      expect(described_class.call(payment: payment)).to be_success
    end

    it 'fails when a source-required method has no source' do
      payment.source = nil
      expect(gateway).not_to receive(:authorize)

      result = described_class.call(payment: payment)

      expect(result).to be_failure
      expect(result.error.value).to eq(I18n.t('spree.payment_processing_failed'))
    end

    it 'invalidates the payment when the card brand is not supported' do
      allow(gateway).to receive(:supports?).and_return(false)
      allow(payment).to receive(:token_based?).and_return(false)

      result = described_class.call(payment: payment)

      expect(result).to be_failure
      expect(payment.reload.status).to eq('invalid')
    end
  end

  describe 'an order carrying other live payments' do
    let(:order) { spree_orders(:empty).tap { |order| order.update!(total: BigDecimal('49.99')) } }
    let(:payment) do
      Spree::Payment.create!(
        order: order,
        payment_method: gateway,
        source: card,
        status: 'checkout',
        amount: 40,
        response_code: nil
      )
    end

    before { allow(gateway).to receive(:capture_at_checkout?).and_return(false) }

    it 'charges only what the others leave owing' do
      Spree::Payment.create!(
        response_code: 'BGS-2',
        order: order,
        payment_method: gateway,
        source: Spree::CreditCard.create!(payment_method: spree_payment_methods(:credit_card), name: 'Spree Commerce', number: '4111111111111111',
                                          month: 12, year: 1.year.from_now.year, verification_value: 123, cc_type: 'visa'),
        status: 'pending',
        amount: 40
      )

      result = described_class.call(payment: payment)

      expect(result).to be_success
      expect(payment.reload.amount).to eq(BigDecimal('9.99'))
      expect(payment).to be_pending
    end

    it 'leaves a completed payment\'s amount alone' do
      Spree::Payment.create!(
        response_code: 'BGS-3',
        order: order,
        payment_method: gateway,
        source: Spree::CreditCard.create!(payment_method: spree_payment_methods(:credit_card), name: 'Spree Commerce', number: '4111111111111111',
                                          month: 12, year: 1.year.from_now.year, verification_value: 123, cc_type: 'visa'),
        status: 'pending',
        amount: 40
      )
      payment.update_columns(status: 'completed')

      described_class.call(payment: payment)

      expect(payment.reload.amount).to eq(40)
    end

    it 'resizes a store-credit payment with a fresh eligibility event for the new amount' do
      Spree::Payment.create!(
        response_code: 'BGS-4',
        order: order,
        payment_method: gateway,
        source: Spree::CreditCard.create!(payment_method: spree_payment_methods(:credit_card), name: 'Spree Commerce', number: '4111111111111111',
                                          month: 12, year: 1.year.from_now.year, verification_value: 123, cc_type: 'visa'),
        status: 'pending',
        amount: 40
      )
      store_credit_payment = Spree::Payment.create!(
        order: order,
        payment_method: Spree::PaymentMethod::StoreCredit.create!(name: 'Store Credit', auto_capture: true, store: store),
        source: Spree::StoreCredit.create!(store: store, customer: order.customer, created_by: spree_admin_users(:admin), amount: 150,
                                           currency: 'USD'),
        amount: 40,
        status: 'checkout'
      )

      described_class.call(payment: store_credit_payment)

      expect(store_credit_payment.reload.amount).to eq(BigDecimal('9.99'))
      eligible = store_credit_payment.source.store_credit_events.where(action: Spree::StoreCredit::ELIGIBLE_ACTION)
      expect(eligible.pluck(:amount)).to include(BigDecimal('9.99'))
    end

    it 'leaves the amount of a payment that completed after it was read' do
      Spree::Payment.create!(
        response_code: 'BGS-5',
        order: order,
        payment_method: gateway,
        source: Spree::CreditCard.create!(payment_method: spree_payment_methods(:credit_card), name: 'Spree Commerce', number: '4111111111111111',
                                          month: 12, year: 1.year.from_now.year, verification_value: 123, cc_type: 'visa'),
        status: 'pending',
        amount: 40
      )
      payment # read while still checkout
      Spree::Payment.find(payment.id).update_columns(status: 'completed')
      expect(gateway).not_to receive(:authorize)

      result = described_class.call(payment: payment) # stale: still reads checkout

      expect(result).to be_success
      expect(Spree::Payment.find(payment.id).amount).to eq(40)
    end

    it 'limits to what is owed once another payment claimed after the first check' do
      sibling = Spree::Payment.create!(
        response_code: 'BGS-6',
        order: order,
        payment_method: gateway,
        source: Spree::CreditCard.create!(payment_method: spree_payment_methods(:credit_card), name: 'Spree Commerce', number: '4111111111111111',
                                          month: 12, year: 1.year.from_now.year, verification_value: 123, cc_type: 'visa'),
        status: 'checkout',
        amount: 40
      )
      # The validate hook runs between the early limit and the claim — the
      # window another request's claim can land in.
      Spree.hooks.register('payments.process.validate') { |_flow| sibling.update_columns(status: 'processing') }
      allow(gateway).to receive(:authorize).and_return(success_response)

      result = described_class.call(payment: payment)

      expect(result).to be_success
      expect(payment.reload.amount).to eq(BigDecimal('9.99'))
    end

    it 'leaves the amount of a payment another run has already claimed' do
      Spree::Payment.create!(
        response_code: 'BGS-7',
        order: order,
        payment_method: gateway,
        source: Spree::CreditCard.create!(payment_method: spree_payment_methods(:credit_card), name: 'Spree Commerce', number: '4111111111111111',
                                          month: 12, year: 1.year.from_now.year, verification_value: 123, cc_type: 'visa'),
        status: 'pending',
        amount: 40
      )
      payment # read while still checkout
      Spree::Payment.find(payment.id).update_columns(status: 'processing')
      expect(gateway).not_to receive(:authorize)

      result = described_class.call(payment: payment) # stale: still reads checkout

      expect(result).to be_success
      expect(Spree::Payment.find(payment.id).amount).to eq(40)
    end

    it 'leaves a payment another run claimed even when no resize is needed' do
      payment # read while still checkout, at 40
      # Another run resized it to what was owed then and claimed it.
      Spree::Payment.find(payment.id).update_columns(status: 'processing', amount: 10)
      expect(gateway).not_to receive(:authorize)

      result = described_class.call(payment: payment) # stale: still reads checkout at 40, and 49.99 is owed

      expect(result).to be_success
      expect(Spree::Payment.find(payment.id).amount).to eq(10)
    end

    it 'charges the amount the row holds when another run resized it after it was read' do
      payment # read while still checkout, at 40
      # Another run resized it to what was owed then, claimed it and failed at the gateway.
      Spree::Payment.find(payment.id).update_columns(status: 'failed', amount: BigDecimal('9.99'))
      charged = gateway.gateway_amount(BigDecimal('9.99'), payment.currency)
      expect(gateway).to receive(:authorize).with(charged, anything, anything).and_return(success_response)

      result = described_class.call(payment: payment) # stale: still reads checkout at 40, and 49.99 is owed

      expect(result).to be_success
      expect(Spree::Payment.find(payment.id).amount).to eq(BigDecimal('9.99'))
    end

    it 'keeps the unsaved source details when refreshing the payment from its row' do
      payment.source.verification_value = '123'
      allow(gateway).to receive(:authorize) do |_amount, source, _options|
        expect(source.verification_value).to eq('123')
        success_response
      end

      expect(described_class.call(payment: payment)).to be_success
    end

    it 'still fails a payment a hook voided before the claim' do
      Spree::Payment.create!(
        response_code: 'BGS-8',
        order: order,
        payment_method: gateway,
        source: Spree::CreditCard.create!(payment_method: spree_payment_methods(:credit_card), name: 'Spree Commerce', number: '4111111111111111',
                                          month: 12, year: 1.year.from_now.year, verification_value: 123, cc_type: 'visa'),
        status: 'pending',
        amount: 40
      )
      Spree.hooks.register('payments.process.validate') { |_flow| Spree::Payment.find(payment.id).update_columns(status: 'void') }
      expect(gateway).not_to receive(:authorize)

      result = described_class.call(payment: payment)

      expect(result).to be_failure
      expect(Spree::Payment.find(payment.id).amount).to eq(40)
    end

    it 'leaves a completed payment on a canceled order as a success' do
      payment.update_columns(status: 'completed')
      order.update_columns(status: 'canceled')
      expect(gateway).not_to receive(:authorize)

      expect(described_class.call(payment: payment)).to be_success
    end

    it 'limits an unsaved payment and saves it with its claim' do
      Spree::Payment.create!(
        response_code: 'BGS-9',
        order: order,
        payment_method: gateway,
        source: Spree::CreditCard.create!(payment_method: spree_payment_methods(:credit_card), name: 'Spree Commerce', number: '4111111111111111',
                                          month: 12, year: 1.year.from_now.year, verification_value: 123, cc_type: 'visa'),
        status: 'pending',
        amount: 40
      )
      unsaved = Spree::Payment.new(order: order, payment_method: gateway, source: card, status: 'checkout', amount: 40)
      allow(gateway).to receive(:authorize).and_return(success_response)

      result = described_class.call(payment: unsaved)

      expect(result).to be_success
      expect(unsaved).to be_persisted
      expect(unsaved.reload.amount).to eq(BigDecimal('9.99'))
    end

    it 'refuses a payment the others already cover' do
      Spree::Payment.create!(
        response_code: 'BGS-10',
        order: order,
        payment_method: gateway,
        source: Spree::CreditCard.create!(payment_method: spree_payment_methods(:credit_card), name: 'Spree Commerce', number: '4111111111111111',
                                          month: 12, year: 1.year.from_now.year, verification_value: 123, cc_type: 'visa'),
        status: 'completed',
        amount: BigDecimal('49.99')
      )
      expect(gateway).not_to receive(:authorize)

      result = described_class.call(payment: payment)

      expect(result).to be_failure
      expect(result.error.value).to eq(I18n.t('spree.order_payment_already_covered'))
      expect(payment.reload).to be_checkout
    end
  end

  describe 'an order batch where a captured payment was partly refunded' do
    let(:check_method) { Spree::PaymentMethod::Check.create!(name: 'Check 1', store: store) }
    let(:order) { spree_orders(:draft) }

    it 'still charges a payment for what the refund left owing' do
      order.update_columns(status: 'draft', completed_at: nil)
      captured = Spree::Payment.create!(
        source: spree_credit_cards(:ready_to_ship),
        order: order,
        payment_method: check_method,
        amount: order.total,
        status: 'completed',
        response_code: nil
      )
      Spree::Refund.create!(
        transaction_id: 'refund-1',
        reason: Spree::RefundReason.create!(name: 'Goodwill 1'),
        status: 'completed',
        payment: captured,
        amount: 10
      )
      order.update_columns(payment_total: order.total - 10)
      top_up = Spree::Payment.create!(
        source: spree_credit_cards(:ready_to_ship),
        order: order,
        payment_method: check_method,
        amount: 10,
        response_code: nil
      )

      order.process_payments!

      expect(top_up.reload.status).to be_in(%w[pending completed])
    end
  end

  describe "keeping the gateway's reason" do
    it 'records why the gateway refused on the payment, each refusal in turn' do
      allow(gateway).to receive(:authorize).and_return(
        Spree::PaymentResponse.new(false, 'Insufficient funds'), Spree::PaymentResponse.new(false, 'Card expired')
      )

      2.times { described_class.call(payment: payment, action: :authorize) }

      expect(payment.reload).to be_failed
      expect(payment.gateway_processing_error_messages).to eq(['Insufficient funds', 'Card expired'])
    end

    it "keeps the gateway's own code beside its reason" do
      allow(gateway).to receive(:authorize).and_return(
        Spree::PaymentResponse.new(false, 'Insufficient funds', {}, failure_kind: :insufficient_funds, reason_code: 'insufficient_funds')
      )

      described_class.call(payment: payment, action: :authorize)

      expect(payment.reload.metadata['gateway_processing_errors']).
        to eq([{ 'message' => 'Insufficient funds', 'code' => 'insufficient_funds' }])
    end

    it "keeps the gateway's own code when it gave no reason" do
      allow(gateway).to receive(:authorize).and_return(
        Spree::PaymentResponse.new(false, '', {}, failure_kind: :expired_card, reason_code: '6')
      )

      described_class.call(payment: payment, action: :authorize)

      expect(payment.reload.metadata['gateway_processing_errors']).to eq([{ 'code' => '6' }])
    end

    it 'records the reason a gateway raises' do
      allow(gateway).to receive(:authorize).and_raise(Spree::Core::GatewayError, 'Adyen refused the request: Invalid card (101)')

      described_class.call(payment: payment, action: :authorize)

      expect(payment.reload.gateway_processing_error_messages).to eq(['Adyen refused the request: Invalid card (101)'])
    end

    it 'records nothing when the outcome is unknown' do
      allow(gateway).to receive(:authorize).and_raise(Spree::Core::AmbiguousGatewayError, 'Adyen did not answer')

      described_class.call(payment: payment, action: :authorize)

      expect(payment.reload.gateway_processing_error_messages).to be_empty
      expect(payment).to be_processing
    end

    it 'records nothing for an answer that leaves the outcome unknown, though the payment fails' do
      allow(gateway).to receive(:authorize).and_return(Spree::PaymentResponse.new(false, 'Adyen did not answer', {}, outcome_unknown: true))

      described_class.call(payment: payment, action: :authorize)

      expect(payment.reload).to be_failed
      expect(payment.gateway_processing_error_messages).to be_empty
    end

    it 'fails the payment when the gateway raises its refusal' do
      allow(gateway).to receive(:authorize).and_raise(Spree::Core::GatewayError, 'Refused')

      described_class.call(payment: payment, action: :authorize)

      expect(payment.reload).to be_failed
    end

    it 'does not record an unreachable gateway as a refusal' do
      allow(gateway).to receive(:authorize).and_raise(Spree::PaymentConnectionError, 'timeout')

      described_class.call(payment: payment, action: :authorize)

      expect(payment.reload).to be_failed
      expect(payment.gateway_processing_error_messages).to be_empty
    end
  end

  describe 'retrying' do
    it 'processes a failed payment again — the failure may have been transient' do
      payment.update_column(:status, 'failed')
      allow(gateway).to receive(:capture_at_checkout?).and_return(false)
      expect(gateway).to receive(:authorize).and_return(success_response)

      expect(described_class.call(payment: payment)).to be_success
      expect(payment.reload).to be_pending
    end
  end

  describe 'racing a concurrent settlement' do
    it 'reports success without the gateway when the webhook settled it first' do
      Spree::Payment.find(payment.id).update_columns(status: 'completed')
      expect(gateway).not_to receive(:authorize)

      result = described_class.call(payment: payment) # stale: still reads checkout

      expect(result).to be_success
      expect(payment.reload).to be_completed
    end
  end

  describe 'hooks' do
    it 'lets a validate handler veto before the gateway is called' do
      expect(gateway).not_to receive(:authorize)
      Spree.hooks.register('payments.process.validate') { |flow| flow.reject!('review first') }

      result = described_class.call(payment: payment)

      expect(result).to be_failure
      expect(result.error.to_s).to eq('review first')
    end
  end
end
