require 'spec_helper'

RSpec.describe Spree::Payments::HandleModificationWebhook do
  use_record_fixtures

  let(:store) { @default_store }
  let(:order) { spree_orders(:placed) }
  let(:payment_method) { Spree::Gateway::Bogus.create!(name: 'Credit Card 1', store: store, preferred_requested_mode: true) }
  let(:payment) do
    create_payment(
      order: order,
      payment_method: payment_method,
      amount: order.total,
      status: 'pending',
      response_code: 'BGS-PAY'
    )
  end

  before do
    allow(Spree::Events).to receive(:enabled?).and_return(true)
    allow(Spree::Events).to receive(:publish)
  end

  def outcome(action, record, metadata = {})
    described_class.call(payment_method: payment_method, action: action, record: record, metadata: metadata)
  end

  def published?(name)
    have_received(:publish).with(name, anything, anything)
  end

  def request_capture(amount = nil)
    Spree::Payments::Capture.call(payment: payment, amount: amount)
    payment.capture_events.sole
  end

  describe 'a capture' do
    let!(:capture_event) { request_capture }

    it 'completes the capture event and the payment when it succeeds' do
      outcome(:capture_succeeded, capture_event)

      expect(capture_event.reload).to be_completed
      expect(payment.reload).to be_completed
      expect(payment.captured_amount).to eq(order.total)
      expect(Spree::Events).to published?('payment.captured')
    end

    it 'completes a session payment that carries no source' do
      payment.update_columns(source_id: nil, source_type: nil)

      outcome(:capture_succeeded, capture_event)

      expect(payment.reload).to be_completed
    end

    it 'changes nothing on a repeat delivery' do
      outcome(:capture_succeeded, capture_event)

      expect { outcome(:capture_succeeded, capture_event) }.not_to(change { [payment.reload.updated_at, capture_event.reload.updated_at] })
    end

    it 'fails the capture event and the payment, recording the reason, when it fails' do
      outcome(:capture_failed, capture_event, 'reason' => 'Authorisation expired')

      expect(capture_event.reload).to be_failed
      expect(payment.reload).to be_failed
      expect(payment.gateway_processing_error_messages).to include('Authorisation expired')
      expect(Spree::Events).to published?('payment.capture_failed')
    end

    it 'takes the money back on a failure after success' do
      outcome(:capture_succeeded, capture_event)
      # What the order status subscriber does on payment.completed, stubbed out here.
      order.refresh_payment_total!
      expect(order.reload.payment_total).to eq(order.total)

      outcome(:capture_failed, capture_event.reload, 'reason' => 'Chargeback')

      expect(capture_event.reload).to be_failed
      expect(payment.reload).to be_failed
      expect(order.reload.payment_total).to eq(0)
      expect(order.payment_status).not_to eq('paid')
    end

    it 'ignores a failure for a capture that already failed' do
      outcome(:capture_failed, capture_event)

      expect { outcome(:capture_failed, capture_event) }.not_to(change { payment.reload.gateway_processing_error_messages })
    end
  end

  describe 'a partial capture' do
    let!(:capture_event) { request_capture(BigDecimal('10')) }

    before do
      allow_any_instance_of(Spree::Gateway::Bogus).to receive(:authorize).
        and_return(Spree::PaymentResponse.new(true, 'ok', {}, authorization: 'BGS-REMAINDER'))
    end

    it 'reports a remainder the gateway cannot authorize without failing the outcome' do
      allow_any_instance_of(Spree::Gateway::Bogus).to receive(:authorize).
        and_return(Spree::PaymentResponse.new(false, 'no session'))
      allow(Rails.error).to receive(:report)

      expect(outcome(:capture_succeeded, capture_event)).to be_success
      expect(payment.reload).to be_completed
      expect(Rails.error).to have_received(:report).with(kind_of(Spree::Core::GatewayError), hash_including(handled: true))
    end

    it 'splits the remainder and authorizes it once the capture succeeds' do
      outcome(:capture_succeeded, capture_event)

      expect(payment.reload).to have_attributes(status: 'completed', amount: 10)
      remainder = order.payments.where.not(id: payment.id).sole
      expect(remainder).to have_attributes(amount: order.total - 10, status: 'pending')
    end
  end

  describe 'a partial capture after the order total came down' do
    let!(:capture_event) { request_capture(BigDecimal('10')) }

    before do
      allow_any_instance_of(Spree::Gateway::Bogus).to receive(:authorize).
        and_return(Spree::PaymentResponse.new(true, 'ok', {}, authorization: 'BGS-REMAINDER'))
      order.update_columns(total: BigDecimal('30'))
    end

    it 'carries only what the order still owes to the remainder' do
      outcome(:capture_succeeded, capture_event)

      remainder = order.payments.where.not(id: payment.id).sole
      expect(remainder).to have_attributes(amount: BigDecimal('20'), status: 'pending')
    end
  end

  describe 'a void' do
    before { Spree::Payments::Void.call(payment: payment) }

    it 'voids the payment when it succeeds' do
      outcome(:void_succeeded, payment.reload)

      expect(payment.reload).to be_void
    end

    it 'changes nothing on a repeat delivery' do
      outcome(:void_succeeded, payment.reload)

      expect { outcome(:void_succeeded, payment.reload) }.not_to(change { payment.reload.updated_at })
    end

    it 'puts a captured payment back to completed when its void fails' do
      payment.update_columns(status: 'requested')
      Spree::PaymentCaptureEvent.create!(payment: payment, amount: payment.amount)

      outcome(:void_failed, payment.reload)

      expect(payment.reload).to be_completed
    end

    it 'puts the payment back to pending, recording the reason, when it fails' do
      outcome(:void_failed, payment.reload, 'reason' => 'Already captured')

      expect(payment.reload).to be_pending
      expect(payment.gateway_processing_error_messages).to include('Already captured')
      expect(Spree::Events).to published?('payment.void_failed')
    end

    it 'ignores a void outcome for a payment waiting on a capture' do
      waiting = create_payment(
        response_code: 'BGS-2',
        order: order,
        payment_method: payment_method,
        status: 'requested'
      )
      Spree::PaymentCaptureEvent.create!(payment: waiting, amount: 10, status: 'requested', transaction_id: 'capture-1')

      outcome(:void_succeeded, waiting)

      expect(waiting.reload).to be_requested
    end
  end

  describe 'a refund' do
    let(:payment) do
      create_payment(
        order: order,
        payment_method: payment_method,
        amount: order.total,
        status: 'completed',
        response_code: 'BGS-PAY'
      )
    end
    let(:refund) { Spree::Refunds::Create.call(payment: payment, amount: 10).value }

    it 'completes the refund and recalculates the order when it succeeds' do
      outcome(:refund_succeeded, refund)

      expect(refund.reload).to be_completed
      expect(order.reload.payment_total).to eq(order.total - 10)
      expect(Spree::Events).to published?('payment.refunded')
    end

    it 'publishes refund.completed once, not again on a repeat delivery' do
      outcome(:refund_succeeded, refund)
      outcome(:refund_succeeded, refund)

      expect(Spree::Events).to have_received(:publish).with('refund.completed', anything, anything).once
    end

    it 'does not publish refund.completed when the refund fails' do
      outcome(:refund_failed, refund, 'reason' => 'Account closed')

      expect(Spree::Events).not_to published?('refund.completed')
    end

    it 'changes nothing on a repeat delivery' do
      outcome(:refund_succeeded, refund)

      expect { outcome(:refund_succeeded, refund) }.not_to(change { refund.reload.updated_at })
    end

    it 'derives the order figures again on a repeat delivery, so a refresh that failed is repaired' do
      refund
      allow_any_instance_of(Spree::Order).to receive(:recalculate_totals!).and_raise(ActiveRecord::StatementInvalid, 'lost connection')
      expect { outcome(:refund_succeeded, refund) }.to raise_error(ActiveRecord::StatementInvalid)
      expect(refund.reload).to be_completed
      expect(order.reload.payment_total).to eq(order.total)

      allow_any_instance_of(Spree::Order).to receive(:recalculate_totals!).and_call_original
      outcome(:refund_succeeded, refund)

      expect(order.reload.payment_total).to eq(order.total - 10)
    end

    # V-3909: return.refund_completed is published from the outcome, not
    # from whether this delivery moved the refund, so a retry still sends it.
    it "completes the return's refund on a retry after a failed refresh" do
      return_record = Spree::Return.create!(
        store: store,
        order: order,
        stock_location: spree_stock_locations(:warehouse),
        status: 'received',
        approved_at: 1.day.ago,
        received_at: Time.current,
        return_line_items: [Spree::ReturnLineItem.new(
          fulfillment_item: order.fulfillment_items.sole,
          line_item: order.line_items.sole,
          variant: order.line_items.sole.variant,
          quantity: 1,
          received_quantity: 1
        )]
      )
      refund.update_columns(originator_type: 'Spree::Return', originator_id: return_record.id)
      return_record.update_columns(refund_completion: 'awaiting')
      allow_any_instance_of(Spree::Order).to receive(:recalculate_totals!).and_raise(ActiveRecord::StatementInvalid, 'lost connection')
      expect { outcome(:refund_succeeded, refund) }.to raise_error(ActiveRecord::StatementInvalid)
      expect(Spree::Events).not_to published?('return.refund_completed')

      allow_any_instance_of(Spree::Order).to receive(:recalculate_totals!).and_call_original
      outcome(:refund_succeeded, refund)
      outcome(:refund_succeeded, refund)

      expect(Spree::Events).to have_received(:publish).with('return.refund_completed', anything, anything).once
    end

    it 'fails the refund and releases its balance when it fails' do
      outcome(:refund_failed, refund, 'reason' => 'Account closed')

      expect(refund.reload).to have_attributes(status: 'failed', failure_reason: 'Account closed')
      expect(payment.reload.credit_allowed).to eq(order.total)
      expect(Spree::Events).to published?('refund.failed')
    end

    # Spree returned this payment and stopped counting it, so a refused
    # refund leaves the buyer charged for nothing.
    it 'reports a refused refund of a payment Spree did not keep' do
      allow(Rails.error).to receive(:report)
      payment.mark_unapplied!

      outcome(:refund_failed, refund, 'reason' => 'Account closed')

      expect(Rails.error).to have_received(:report).with(
        an_instance_of(described_class::FailedReturn),
        hash_including(handled: false, severity: :error, context: hash_including(payment_id: payment.id))
      )
    end

    # A redelivery finds the refund already failed and reports nothing, so the
    # report cannot wait on steps that may raise.
    it 'reports a refused refund even when refreshing the order fails' do
      allow(Rails.error).to receive(:report)
      payment.mark_unapplied!
      allow_any_instance_of(described_class).to receive(:rederive_order_figures).and_raise(ActiveRecord::Deadlocked)

      expect { outcome(:refund_failed, refund, 'reason' => 'Account closed') }.to raise_error(ActiveRecord::Deadlocked)
      expect(Rails.error).to have_received(:report).with(an_instance_of(described_class::FailedReturn), anything)
    end

    it 'does not report a refused refund of a payment Spree kept' do
      allow(Rails.error).to receive(:report)

      outcome(:refund_failed, refund, 'reason' => 'Account closed')

      expect(Rails.error).not_to have_received(:report)
    end

    it 'gives the money back to the order on a failure after success' do
      outcome(:refund_succeeded, refund)
      outcome(:refund_failed, refund.reload, 'reason' => 'Reversed')

      expect(refund.reload).to be_failed
      expect(order.reload.payment_total).to eq(order.total)
    end
  end

  # V-3933: a return refunded through a provider that answers later stayed
  # refunded, with nothing given back, when the provider refused the refund.
  describe "a return's refund" do
    let(:return_record) { create(:received_return, store: store) }
    let(:payment_method) { return_record.order.payments.completed.first.payment_method }

    before { payment_method.update!(preferred_requested_mode: true) }

    def refund_return(**arguments)
      Spree::Returns::Refund.call(return_record: return_record.reload, **arguments).tap { |result| expect(result).to be_success }
      return_record.refunds.order(:id).last
    end

    it 'reopens the return when the provider refuses its only refund' do
      refund = refund_return

      outcome(:refund_failed, refund, 'reason' => 'Account closed')

      expect(return_record.reload).to have_attributes(status: 'received', refunded_at: nil, refund_completion: nil)
      expect(return_record.refundable_total).to eq(return_record.refund_total)
    end

    it 'accepts a second refund once the first was refused' do
      outcome(:refund_failed, refund_return)

      second = refund_return

      expect(second).to be_requested
      expect(return_record.reload).to be_refunded
    end

    it 'reopens the return when the refusal arrives after the provider confirmed the refund' do
      refund = refund_return
      outcome(:refund_succeeded, refund)
      expect(return_record.reload.refund_completion).to eq('published')

      outcome(:refund_failed, refund.reload, 'reason' => 'Reversed')

      expect(return_record.reload).to have_attributes(status: 'received', refund_completion: nil)
    end

    it 'keeps the return refunded when other money still stands against it' do
      refund = refund_return(amount: 5)
      create(:store_credit, originator: return_record, amount: 5, currency: return_record.currency,
                            customer: return_record.order.customer, store: store)

      outcome(:refund_failed, refund)

      expect(return_record.reload).to be_refunded
    end

    # The refund workflow may still be draining other payments, so the
    # webhook leaves the return alone and the workflow reopens it at the end.
    it 'reopens the return once the workflow finishes when the refusal lands mid-run' do
      allow(Spree.refund_create_workflow).to receive(:call).and_wrap_original do |original, **arguments|
        original.call(**arguments).tap do |result|
          outcome(:refund_failed, result.value)
          expect(return_record.reload).to be_refunded
        end
      end

      Spree::Returns::Refund.call(return_record: return_record.reload)

      expect(return_record.reload).to have_attributes(status: 'received', refunded_at: nil)
    end

    # The refusal reopens the return before the workflow reaches its own
    # check, and a new refund claims it meanwhile.
    it "does not reopen a newer refund's claim when the workflow finishes" do
      allow(return_record).to receive(:complete_refund!).and_wrap_original do |original, **arguments|
        original.call(**arguments).tap do
          outcome(:refund_failed, return_record.refunds.sole)
          Spree::Return.find(return_record.id).update!(status: 'refunded', refunded_at: 1.second.from_now)
        end
      end

      Spree::Returns::Refund.call(return_record: return_record)

      expect(return_record.reload).to be_refunded
    end

    it 'does not cancel more gift cards when the return is refunded again' do
      line_item = return_record.return_line_items.first.line_item
      line_item.product.update_column(:gift_card, true)
      cards = create_list(:gift_card, 3, line_item: line_item, store: store)

      outcome(:refund_failed, refund_return)
      refund_return

      expect(cards.map(&:reload).count(&:canceled?)).to eq(1)
    end

    # The card the refused return took stays its own, so another return of the
    # same line still takes one.
    it "does not charge a reopened return's cancelled gift card to another return" do
      other = create(:received_return, store: store, order: return_record.order)
      line_item = return_record.return_line_items.first.line_item
      other.return_line_items.first.update_columns(line_item_id: line_item.id)
      line_item.product.update_column(:gift_card, true)
      cards = create_list(:gift_card, 3, line_item: line_item, store: store)

      outcome(:refund_failed, refund_return)
      expect(Spree::Returns::Refund.call(return_record: other)).to be_success

      expect(cards.map(&:reload).count(&:canceled?)).to eq(2)
    end

    # A redelivery of the old refusal lands while a new refund of the reopened
    # return is being sent: reopening then would let it be paid twice.
    it 'does not reopen the return again on a redelivery after a new refund' do
      first = refund_return
      outcome(:refund_failed, first)
      # The new refund has claimed the return; its refund row is not written yet.
      return_record.reload.update!(status: 'refunded', refunded_at: Time.current)

      outcome(:refund_failed, first.reload)

      expect(return_record.reload).to be_refunded
    end
  end

  # A mismatch fails the same way on every retry, so it is reported and not
  # retried.
  describe 'guards' do
    before { allow(Rails.error).to receive(:report) }

    it 'reports an outcome naming the wrong kind of record and acts on nothing' do
      payment.update_columns(status: 'requested')

      expect(outcome(:refund_succeeded, payment)).to be_success
      expect(payment.reload).to be_requested
      expect(Rails.error).to have_received(:report).with(kind_of(ArgumentError), hash_including(handled: true))
    end

    it "reports an outcome for another method's payment and acts on nothing" do
      other = create_payment(response_code: 'BGS-4', order: order, status: 'requested')

      expect(outcome(:void_succeeded, other)).to be_success
      expect(other.reload).to be_requested
      expect(Rails.error).to have_received(:report).with(kind_of(ArgumentError), hash_including(handled: true))
    end
  end
end
