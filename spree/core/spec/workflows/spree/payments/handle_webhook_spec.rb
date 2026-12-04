require 'spec_helper'

RSpec.describe Spree::Payments::HandleWebhook do
  subject { described_class }

  let(:store) { @default_store }
  let(:order) { create(:order_with_line_items, store: store) }
  let(:payment_method) { create(:bogus_payment_method) }
  let(:payment_session) { create(:bogus_payment_session, order: order, payment_method: payment_method, amount: order.total) }

  before do
    order.shipments.each { |s| s.update_column(:state, 'ready') }
  end

  describe '#call' do
    # Manual capture and delayed-notification banks complete the session while
    # the payment is only authorized; the capture webhook that follows must
    # still settle it.
    context 'when a capture follows an authorization on the same session' do
      before do
        subject.call(payment_method: payment_method, action: :authorized, payment_session: payment_session)
      end

      it 'leaves the session completed with the payment pending' do
        expect(payment_session.reload).to be_completed
        expect(order.payments.last).to be_pending
      end

      it 'completes the payment when the capture arrives' do
        subject.call(payment_method: payment_method, action: :captured, payment_session: payment_session.reload)

        payment = order.payments.reload.last
        expect(payment).to be_completed
        expect(payment.capture_events.sum(:amount)).to eq(payment.amount)
      end

      it 'does not record a second capture on a replayed capture webhook' do
        subject.call(payment_method: payment_method, action: :captured, payment_session: payment_session.reload)

        expect {
          subject.call(payment_method: payment_method, action: :captured, payment_session: payment_session.reload)
        }.not_to change { order.payments.reload.last.capture_events.count }
      end
    end

    context 'when the payment is waiting on its provider' do
      before do
        subject.call(payment_method: payment_method, action: :authorized, payment_session: payment_session)
        order.payments.last.update_column(:status, 'requested')
      end

      it 'leaves it alone on a redelivered authorization' do
        result = subject.call(payment_method: payment_method, action: :captured, payment_session: payment_session.reload)

        expect(result).to be_success
        expect(order.payments.reload.last).to be_requested
        expect(order.payments.last.capture_events).to be_empty
      end
    end

    context 'with :captured action' do
      it 'fetches provider data before taking the order lock' do
        expect(payment_session).to receive(:prepare_for_settlement!).and_call_original

        subject.call(payment_method: payment_method, action: :captured, payment_session: payment_session)
      end

      it 'passes the metadata to the settlement' do
        expect(payment_session).to receive(:settle_payment!).
          with(captured: true, metadata: { 'psp_reference' => 'PSP123' }).and_call_original

        subject.call(
          payment_method: payment_method, action: :captured, payment_session: payment_session,
          metadata: { 'psp_reference' => 'PSP123' }
        )
      end

      it 'creates a payment record' do
        expect {
          subject.call(payment_method: payment_method, action: :captured, payment_session: payment_session)
        }.to change { order.payments.count }.by(1)
      end

      it 'completes the payment session' do
        subject.call(payment_method: payment_method, action: :captured, payment_session: payment_session)

        expect(payment_session.reload.status).to eq('completed')
      end

      it 'completes the payment' do
        subject.call(payment_method: payment_method, action: :captured, payment_session: payment_session)

        expect(order.reload.payments.first.status).to eq('completed')
      end

      it 'completes the order with payment_state=paid' do
        subject.call(payment_method: payment_method, action: :captured, payment_session: payment_session)

        order.reload
        expect(order.completed_at).to be_present
        expect(order.payment_state).to eq('paid')
      end

      it 'returns success' do
        result = subject.call(payment_method: payment_method, action: :captured, payment_session: payment_session)

        expect(result).to be_success
      end
    end

    context 'with :authorized action and a manual-capture payment method' do
      let(:payment_method) { create(:bogus_payment_method, capture_method: 'manual') }

      it 'creates a payment record in pending state' do
        result = subject.call(payment_method: payment_method, action: :authorized, payment_session: payment_session)

        expect(result).to be_success
        expect(order.reload.payments.count).to eq(1)
        expect(order.payments.first.status).to eq('pending')
      end

      it 'completes the payment session' do
        subject.call(payment_method: payment_method, action: :authorized, payment_session: payment_session)

        expect(payment_session.reload.status).to eq('completed')
      end

      it 'completes the order but leaves payment_state as balance_due (funds on hold, not captured)' do
        subject.call(payment_method: payment_method, action: :authorized, payment_session: payment_session)

        order.reload
        expect(order.completed_at).to be_present
        # 6.0 payment_status domain: an uncaptured hold reports 'authorized'
        expect(order.payment_state).to eq('authorized')
      end
    end

    context 'with :failed action' do
      it 'fails the payment session' do
        result = subject.call(payment_method: payment_method, action: :failed, payment_session: payment_session)

        expect(result).to be_success
        expect(payment_session.reload.status).to eq('failed')
      end

      it 'does not create a payment' do
        expect {
          subject.call(payment_method: payment_method, action: :failed, payment_session: payment_session)
        }.not_to change { order.payments.count }
      end

      it 'does not complete the order' do
        subject.call(payment_method: payment_method, action: :failed, payment_session: payment_session)

        expect(order.reload.completed_at).to be_nil
      end
    end

    # A provider can settle a payment before the money moves and refuse it
    # later; the session says whether a refusal names its payment.
    context 'with :refused action after the session settled a payment without the money' do
      let(:refused) { { 'psp_reference' => 'PSP123' } }

      before do
        subject.call(payment_method: payment_method, action: :authorized, payment_session: payment_session)
        payment_session.reload
        allow(payment_session).to receive(:refused_payment?).and_return(true)
      end

      def refuse
        subject.call(payment_method: payment_method, action: :refused, payment_session: payment_session, metadata: refused)
      end

      it 'records the failure kind the provider gave, or a decline' do
        refused['failure_kind'] = 'source_invalid'
        refuse
        expect(order.payments.reload.last.failure_kind).to eq('source_invalid')
      end

      it 'records a decline when the provider gave no failure kind' do
        refuse
        expect(order.payments.reload.last.failure_kind).to eq('declined')
      end

      it "records the provider's reason on the payment" do
        refused['reason'] = 'FRAUD'

        refuse

        expect(order.payments.reload.last.gateway_processing_error_messages).to eq(['FRAUD'])
      end

      it 'fails the payment, so the order no longer counts it, and leaves the session as it was' do
        expect(refuse).to be_success
        expect(payment_session).to have_received(:refused_payment?).with(order.payments.last, refused)
        expect(order.payments.reload.last).to be_failed
        expect(order.reload.payment_state).to eq('none')
        expect(payment_session.reload).to be_completed
      end

      it 'asks whether the refusal names the payment under its lock, seeing what an authorisation wrote meanwhile' do
        stale = order.payments.last
        allow(payment_session).to receive(:own_payment).and_return(stale)
        Spree::Payment.where(id: stale.id).update_all(metadata: { 'authorised' => true })
        allow(payment_session).to receive(:refused_payment?) { |payment, _| !payment.metadata.key?('authorised') }

        refuse

        expect(stale.reload).to be_pending
      end

      it 'leaves the payment alone when the refusal does not name it' do
        allow(payment_session).to receive(:refused_payment?).and_return(false)

        refuse

        expect(order.payments.reload.last).to be_pending
      end

      it 'leaves a captured payment alone' do
        order.payments.last.update_column(:status, 'completed')

        refuse

        expect(order.payments.reload.last).to be_completed
      end

      it 'leaves a payment waiting on its provider alone' do
        order.payments.last.update_column(:status, 'requested')

        refuse

        expect(order.payments.reload.last).to be_requested
      end

      it 'leaves a payment mid-capture alone' do
        order.payments.last.update_column(:status, 'processing')

        refuse

        expect(order.payments.reload.last).to be_processing
      end
    end

    context 'with :failed action after the session settled a payment' do
      before do
        subject.call(payment_method: payment_method, action: :authorized, payment_session: payment_session)
      end

      it 'leaves the payment alone, since a failure of an earlier attempt can arrive late' do
        subject.call(payment_method: payment_method, action: :failed, payment_session: payment_session.reload)

        expect(order.payments.reload.last).to be_pending
      end
    end

    context 'with :canceled action' do
      it 'cancels the payment session' do
        result = subject.call(payment_method: payment_method, action: :canceled, payment_session: payment_session)

        expect(result).to be_success
        expect(payment_session.reload.status).to eq('canceled')
      end
    end

    context 'when payment_session is nil' do
      it 'returns success without processing' do
        result = subject.call(payment_method: payment_method, action: :captured, payment_session: nil)

        expect(result).to be_success
      end
    end

    context 'when order is already completed' do
      before do
        order.update_columns(status: 'placed', completed_at: Time.current)
      end

      it 'still creates the payment and completes the session' do
        result = subject.call(payment_method: payment_method, action: :captured, payment_session: payment_session)

        expect(result).to be_success
        expect(payment_session.reload.status).to eq('completed')
        expect(order.payments.count).to eq(1)
      end
    end

    # Replay protection keys off the payment, not the session: an authorized
    # session is completed while its payment is still pending, and the capture
    # webhook that follows must be able to settle it.
    context 'when the payment is already completed' do
      before do
        subject.call(payment_method: payment_method, action: :captured, payment_session: payment_session)
      end

      it 'does not fail on duplicate webhook' do
        result = subject.call(payment_method: payment_method, action: :captured, payment_session: payment_session.reload)

        expect(result).to be_success
      end

      it 'does not create a duplicate payment' do
        expect {
          subject.call(payment_method: payment_method, action: :captured, payment_session: payment_session.reload)
        }.not_to change { order.payments.reload.count }
      end
    end

    # The payment can complete without the order (synchronous confirmation, or
    # an earlier delivery whose order completion did not stick); the next
    # delivery or job retry must still place the order.
    context 'when the payment is completed but the order is not' do
      before do
        allow(Spree.carts_complete_workflow).to receive(:call)
        subject.call(payment_method: payment_method, action: :captured, payment_session: payment_session)
        allow(Spree.carts_complete_workflow).to receive(:call).and_call_original
      end

      it 'completes the order on the next delivery without a second payment' do
        expect(order.reload).not_to be_completed
        expect(order.payments.completed.count).to eq(1)

        result = subject.call(payment_method: payment_method, action: :captured, payment_session: payment_session.reload)

        expect(result).to be_success
        expect(order.reload).to be_completed
        expect(order.payments.reload.count).to eq(1)
      end

      it 'completes a session left processing by the earlier delivery' do
        payment_session.update_column(:status, 'processing')

        subject.call(payment_method: payment_method, action: :captured, payment_session: payment_session.reload)

        expect(payment_session.reload.status).to eq('completed')
      end
    end

    # SANDBOX-V2-1Y: the storefront's confirm settled the session on the cart,
    # then the shopper emptied the cart from another tab before it completed.
    # The webhook could never place the order, retried a failure that could
    # not change, and the buyer stayed charged without one.
    context 'when the shopper edits the cart after the gateway took the money' do
      let(:cart) { create(:cart_ready_for_delivery, store: store) }
      let(:cart_session) do
        create(:bogus_payment_session, cart: cart, payment_method: payment_method, amount: cart.total)
      end
      let!(:line_item) { cart.line_items.first }

      before do
        # The synchronous confirm: payment settled, session completed, cart
        # not yet completed.
        cart_session.settle_payment!(captured: true)
        cart_session.complete
      end

      it 'refuses the edit, so the webhook still places the order for what was paid' do
        removal = Spree.cart_upsert_items_workflow.call(
          cart: cart.reload,
          items: [{ variant_id: line_item.variant_id, quantity: 0 }]
        )

        expect(removal).to be_failure
        expect(removal.error.value[:code]).to eq('completion_in_progress')

        result = subject.call(payment_method: payment_method, action: :captured, payment_session: cart_session.reload)

        expect(result).to be_success
        expect(cart.reload.completed_at).to be_present
        expect(cart.order).to be_placed
        expect(cart.order.line_items.sum(:quantity)).to eq(line_item.quantity)
        expect(cart.order.payments.completed.count).to eq(1)
      end
    end

    # The gateway's money arrived for a cart that cannot become an order —
    # here it lost its email before the payment settled. Completion fails
    # whatever the retry, so the settled payment must stay recorded on the
    # cart instead of rolling back with the failed completion.
    context 'when the cart cannot complete after the gateway took the money' do
      let(:cart) { create(:cart_ready_for_delivery, store: store) }
      let(:cart_session) do
        create(:bogus_payment_session, cart: cart, payment_method: payment_method, amount: cart.total)
      end

      before { cart.update_column(:email, nil) }

      it 'fails with the requirement the cart does not meet' do
        result = subject.call(payment_method: payment_method, action: :captured, payment_session: cart_session)

        expect(result).to be_failure
        expect(result.error.code).to eq('validation_failed')
        expect(result.error.value[:errors].pluck(:code)).to include('email_required')
        expect(cart.reload.completed_at).to be_nil
      end

      it 'keeps the settled payment and completed session, fencing the cart' do
        subject.call(payment_method: payment_method, action: :captured, payment_session: cart_session)

        expect(cart.reload.payments.completed.count).to eq(1)
        expect(cart_session.reload).to be_completed
        expect(cart).to be_payment_session_settled
      end

      it 'places the order without a second payment once a delivery can complete it' do
        subject.call(payment_method: payment_method, action: :captured, payment_session: cart_session)
        cart.update_column(:email, 'buyer@example.com')

        result = subject.call(payment_method: payment_method, action: :captured, payment_session: cart_session.reload)

        expect(result).to be_success
        expect(cart.reload.order).to be_placed
        expect(cart.order.payments.count).to eq(1)
      end
    end

    # The session was opened while the buyer still acted for the company the
    # cart names; staff removed them before the gateway's money arrived.
    # Placing the order would keep the company's terms, so the settlement is
    # kept on the fenced cart and the failure reaches staff.
    context 'when the buyer leaves the company the cart names before the payment settles' do
      let(:customer) { create(:customer) }
      let(:company) { create(:company, store: store) }
      let!(:membership) { create(:company_membership, company: company, customer: customer) }
      let(:cart) { create(:cart_ready_for_delivery, store: store, customer: customer) }
      let(:cart_session) do
        create(:bogus_payment_session, cart: cart, payment_method: payment_method, amount: cart.total)
      end

      before do
        cart.update!(company: company)
        cart_session
        membership.destroy!
      end

      it 'keeps the payment on the cart and fails with the company requirement' do
        result = subject.call(payment_method: payment_method, action: :captured, payment_session: cart_session)

        expect(result).to be_failure
        expect(result.error.code).to eq('validation_failed')
        expect(result.error.value[:errors].pluck(:code)).to include('company_unavailable')
        expect(cart.reload.completed_at).to be_nil
        expect(cart.payments.completed.count).to eq(1)
        expect(cart).to be_payment_session_settled
      end
    end

    context 'when the session was completed without a payment' do
      before do
        payment_session.update_column(:status, 'completed')
      end

      # The session-status guard used to strand these — settlement never ran.
      it 'still settles the payment' do
        expect {
          subject.call(payment_method: payment_method, action: :captured, payment_session: payment_session)
        }.to change { order.payments.reload.count }.by(1)
      end
    end
  end
end
