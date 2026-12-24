require 'spec_helper'

RSpec.describe Spree::PaymentSessions::ReturnPayment do
  use_record_fixtures

  let(:store) { @default_store }
  let(:payment_method) { Spree::Gateway::Bogus.create!(name: 'Credit Card 1', store: store) }
  let(:cart) { spree_carts(:ready_for_delivery) }
  let(:payment_session) do
    Spree::PaymentSessions::Bogus.create!(
      external_id: 'bogus_1',
      external_data: { 'client_secret' => 'bogus_secret_1' },
      status: 'pending',
      currency: 'USD',
      cart: cart,
      payment_method: payment_method,
      amount: cart.total
    )
  end

  def call
    described_class.call(payment_session: payment_session.reload, reason: 'its cart cannot be completed (validation_failed)')
  end

  before { allow(Rails.error).to receive(:report) }

  # A refund reads the payment's amount in its owner's currency, which is
  # not the currency the money was taken in.
  context 'when the payment was captured in another currency than its cart\'s' do
    let!(:payment) do
      payment_session.update_columns(currency: 'JPY')
      payment_session.settle_payment!(captured: true)
      payment_session.complete
      payment_session.own_payment
    end

    it 'reports it for staff to refund instead of refunding the wrong amount' do
      expect(call).to be_success

      expect(payment.refunds).to be_empty
      expect(payment.reload).to be_unapplied
      # Its amount is in another currency, so it must not count as paid.
      expect(payment.status).to eq('invalid')
      expect(payment.owner.reload.payment_total).to eq(0)
      expect(Rails.error).to have_received(:report).
        with(an_instance_of(described_class::PaymentReturned), hash_including(source: 'spree.payments.return'))
      expect(payment_session.reload.status).to eq('canceled')
    end
  end

  # The session and its cart share a currency, but the provider took another.
  context 'when the provider captured it in another currency than the session\'s' do
    let!(:payment) do
      payment_session.settle_payment!(captured: true, metadata: { Spree::Payment::PROVIDER_CURRENCY => 'EUR' })
      payment_session.complete
      payment_session.own_payment
    end

    it 'reports it for staff to refund instead of refunding the wrong amount' do
      expect(call).to be_success

      expect(payment.refunds).to be_empty
      expect(Rails.error).to have_received(:report).
        with(having_attributes(message: /was for [\d.]+ USD and paid in EUR, for a payment in USD/), anything)
    end

    # The report may reach no error tracker, so the payment carries it too.
    it 'keeps the instruction on the payment, once however often it runs' do
      call
      call

      expect(payment.reload.metadata).to include(Spree::Payment::REFUND_BY_HAND => true)
      expect(payment.gateway_processing_error_messages).to contain_exactly(/paid in EUR.*refund it there/)
      expect(Rails.error).to have_received(:report).
        with(an_instance_of(described_class::PaymentReturned), hash_including(source: 'spree.payments.return'))
    end
  end

  # The provider's currency matches the cart's, but the session's does not,
  # so the amount recorded is the session's, not what the provider took.
  context 'when only the session\'s currency differs from the cart\'s and the provider\'s' do
    let!(:payment) do
      payment_session.update_columns(currency: 'EUR')
      payment_session.settle_payment!(captured: true, metadata: { Spree::Payment::PROVIDER_CURRENCY => 'USD' })
      payment_session.complete
      payment_session.own_payment
    end

    it 'leaves the refund to staff' do
      expect(call).to be_success

      expect(payment.refunds).to be_empty
      expect(payment.reload.metadata).to include(Spree::Payment::REFUND_BY_HAND => true)
      expect(payment.gateway_processing_error_messages).
        to contain_exactly(/was for [\d.]+ EUR and paid in USD, for a payment in USD/)
    end
  end

  context 'when the payment is captured' do
    let!(:payment) do
      payment_session.settle_payment!(captured: true)
      payment_session.complete
      payment_session.own_payment
    end

    it 'refunds all of it as a payment not applied' do
      expect(call).to be_success

      refund = payment.refunds.sole
      expect(refund.amount).to eq(payment.amount)
      expect(refund).to be_completed
      expect(refund.reason.name).to eq(Spree::RefundReason::PAYMENT_NOT_APPLIED_REASON)
    end

    it 'stops counting the payment, so the cart is unlocked and owes its total again' do
      expect(cart.reload).to be_payment_session_settled

      call

      expect(payment.reload.status).to eq('invalid')
      expect(payment).to be_unapplied
      expect(cart.reload.payment_total).to eq(0)
      expect(cart.amount_due).to eq(cart.total)
      expect(cart).not_to be_completion_claimed
    end

    it 'cancels the session' do
      call

      expect(payment_session.reload).to be_canceled
    end

    it 'reports the return once, naming the session and why' do
      call

      expect(Rails.error).to have_received(:report).once.with(
        an_instance_of(described_class::PaymentReturned),
        hash_including(handled: true, severity: :warning, source: 'spree.payments.return',
                       context: hash_including(payment_session_id: payment_session.id, payment_id: payment.id,
                                               reason: 'its cart cannot be completed (validation_failed)'))
      )
    end

    it 'asks for nothing twice when run again' do
      call

      expect(call).to be_success
      expect(payment.refunds.count).to eq(1)
      expect(Rails.error).to have_received(:report).once
    end

    it 'keeps the payment counting when refreshing its cart fails, so a later run finishes it' do
      allow_any_instance_of(Spree::Cart).to receive(:refresh_payment_total!).and_raise(ActiveRecord::Deadlocked)

      expect { call }.to raise_error(ActiveRecord::Deadlocked)
      expect(payment.reload).to be_completed

      allow_any_instance_of(Spree::Cart).to receive(:refresh_payment_total!).and_call_original
      expect(call).to be_success

      expect(payment.refunds.count).to eq(1)
      expect(payment.reload.status).to eq('invalid')
      expect(cart.reload.payment_total).to eq(0)
      expect(payment_session.reload).to be_canceled
    end

    # Adyen confirms refunds by webhook; the buyer must not wait for it.
    context 'when the provider confirms the refund later' do
      before { payment_method.update!(preferred_requested_mode: true) }

      it 'stops counting the payment while the refund is requested' do
        call

        expect(payment.refunds.sole).to be_requested
        expect(payment.reload.status).to eq('invalid')
        expect(cart.reload).not_to be_completion_claimed
      end
    end

    # The webhook job and the storefront can return the same payment at once.
    context 'when another return refunded it first' do
      before do
        allow(Spree.refund_create_workflow).to receive(:call) do
          payment.refunds.create!(amount: payment.amount, status: 'completed',
                                  reason: Spree::RefundReason.payment_not_applied_reason(store))
          Spree::ServiceModule::Result.new(false, nil, Spree::ServiceModule::ResultError.new('refund_amount_exceeds_balance'))
        end
      end

      it 'succeeds without reporting it again, and still stops counting the payment' do
        expect(call).to be_success

        expect(payment.reload.status).to eq('invalid')
        expect(payment_session.reload).to be_canceled
        expect(Rails.error).not_to have_received(:report)
      end
    end

    context 'when the provider refuses the refund' do
      before do
        allow_any_instance_of(Spree::Gateway::Bogus).to receive(:credit).and_raise(Spree::Core::GatewayError, 'Refund declined')
      end

      it 'fails and leaves the payment counting and the session open for a retry' do
        result = call

        expect(result).to be_failure
        expect(result.error.to_s).to include('Refund declined')
        expect(payment.reload).to be_completed
        expect(payment_session.reload).to be_completed
      end
    end
  end

  context 'when the payment is only authorised' do
    let!(:payment) do
      payment_session.settle_payment!(captured: false)
      payment_session.complete
      payment_session.own_payment
    end

    it 'voids it and unlocks the cart' do
      expect(call).to be_success

      expect(payment.reload).to be_void
      expect(payment.refunds).to be_empty
      expect(cart.reload).not_to be_completion_claimed
      expect(payment_session.reload).to be_canceled
    end

    # The cart stays locked until the provider confirms the void.
    context 'when the provider confirms the void later' do
      before { payment_method.update!(preferred_requested_mode: true) }

      it 'waits on the void and asks for it once' do
        call
        expect(payment.reload).to be_requested
        expect(payment.requested_action).to eq('void')

        expect(call).to be_success
        expect(Rails.error).to have_received(:report).once
      end
    end
  end

  context 'when a capture of the payment is still waiting on its provider' do
    let!(:payment) do
      payment_session.settle_payment!(captured: false)
      payment = payment_session.own_payment
      payment.update_column(:status, 'requested')
      payment.capture_events.create!(amount: payment.amount, status: 'requested')
      payment
    end

    it 'fails without asking for the money, so a retry can return it once captured' do
      result = call

      expect(result).to be_failure
      expect(result.error.to_s).to eq(I18n.t('spree.payment_requested_awaiting_provider'))
      expect(payment.reload.refunds).to be_empty
      expect(payment).to be_requested
    end
  end

  context 'when no payment was recorded for the session' do
    it 'cancels the session' do
      payment_session.update_column(:status, 'processing')

      expect(call).to be_success
      expect(payment_session.reload).to be_canceled
      expect(Rails.error).not_to have_received(:report)
    end
  end

  # Another completion placed the cart with this payment after the caller
  # found the cart blocked.
  context 'when the cart was placed with the payment meanwhile' do
    let!(:payment) do
      payment_session.settle_payment!(captured: true)
      payment_session.complete
      payment_session.own_payment
    end

    before do
      order = spree_orders(:empty)
      Spree::Payment.where(id: payment.id).update_all(cart_id: nil, order_id: order.id)
      Spree::PaymentSession.where(id: payment_session.id).update_all(cart_id: nil, order_id: order.id)
    end

    it 'leaves the payment and its session alone, even for a caller holding the session as it was' do
      result = described_class.call(payment_session: payment_session, reason: 'its cart cannot be completed (validation_failed)')

      expect(result).to be_failure
      expect(result.error.code).to eq('payment_applied')
      expect(payment.reload).not_to be_unapplied
      expect(payment.refunds).to be_empty
      expect(payment).to be_completed
      expect(payment_session.reload).to be_completed
    end
  end

  # A split checkout holds its payments on the order group, shared by every
  # seller's order.
  context 'when the payment was recorded on a split checkout' do
    let(:group) do
      Spree::OrderGroup.create!(store: store, customer: spree_customers(:jane), currency: 'USD', email: 'jane@example.com').tap do |group|
        spree_orders(:empty).update!(order_group: group, seller: spree_sellers(:northwind))
        spree_orders(:other_empty).update!(order_group: group, seller: spree_sellers(:lakeside))
      end
    end
    let(:child) { group.orders.first }
    let(:payment_session) do
      Spree::PaymentSessions::Bogus.create!(
        external_id: 'bogus_2',
        external_data: { 'client_secret' => 'bogus_secret_2' },
        status: 'pending',
        currency: 'USD',
        order: child,
        payment_method: payment_method,
        amount: 50
      )
    end
    let!(:payment) do
      group.orders.each { |order| order.update_columns(status: 'placed', completed_at: Time.current, total: 25) }
      Spree::Payment.create!(
        source: spree_credit_cards(:ready_to_ship),
        response_code: 'BGS-1',
        order: nil,
        order_group: group,
        payment_method: payment_method,
        amount: 50,
        status: 'completed'
      )
      payment_session.settle_payment!(captured: true)
      payment_session.own_payment
    end

    it "refunds all of it without naming a seller's order, and stops counting it" do
      expect(payment.order_group).to eq(group)
      expect(payment).to be_unapplied

      expect(call).to be_success

      refund = payment.refunds.sole
      expect(refund.amount).to eq(50)
      expect(refund.order).to be_nil
      expect(payment.reload.status).to eq('invalid')
      expect(payment_session.reload).to be_canceled
    end
  end

  context 'when the payment belongs to a placed order' do
    let(:order) { spree_orders(:placed) }
    let(:payment_session) do
      Spree::PaymentSessions::Bogus.create!(
        external_id: 'bogus_3',
        external_data: { 'client_secret' => 'bogus_secret_3' },
        status: 'pending',
        currency: 'USD',
        order: order,
        payment_method: payment_method,
        amount: order.total
      )
    end
    let!(:paid) do
      Spree::Payment.create!(
        payment_method: spree_payment_methods(:credit_card),
        source: spree_credit_cards(:ready_to_ship),
        response_code: 'BGS-2',
        order: order,
        amount: order.total,
        status: 'completed'
      )
    end
    let!(:payment) do
      payment_session.settle_payment!(captured: true)
      payment_session.own_payment
    end

    before { order.recalculate_totals! }

    it 'keeps the payment listed with its refund, while the order reads paid' do
      expect(payment).to be_unapplied

      call

      expect(order.payments.reload).to include(payment)
      expect(payment.reload.status).to eq('invalid')
      expect(payment.refunds.sole.amount).to eq(payment.amount)
      expect(order.reload.payment_total).to eq(order.total)
      expect(order.payment_status).to eq('paid')
    end
  end
end
