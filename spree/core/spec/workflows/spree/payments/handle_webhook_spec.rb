require 'spec_helper'

RSpec.describe Spree::Payments::HandleWebhook do
  use_record_fixtures

  subject { described_class }

  let(:store) { @default_store }
  let(:order) { spree_orders(:draft) }
  let(:payment_method) { Spree::Gateway::Bogus.create!(name: 'Credit Card 1') }
  let(:payment_session) do
    Spree::PaymentSessions::Bogus.create!(
      external_id: 'bogus_1',
      external_data: { 'client_secret' => 'bogus_secret_1' },
      status: 'pending',
      currency: 'USD',
      order: order,
      payment_method: payment_method,
      amount: order.total
    )
  end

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
      let(:payment_method) { Spree::Gateway::Bogus.create!(name: 'Credit Card 2', capture_method: 'manual') }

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

      it 'records the declined attempt as a failed payment that takes no money' do
        expect {
          subject.call(payment_method: payment_method, action: :failed, payment_session: payment_session)
        }.to change { order.payments.failed.count }.by(1)

        expect(order.payments.valid).to be_empty
        expect(order.reload.payment_total).to eq(0)
      end

      it 'records the failure kind the gateway parsed' do
        subject.call(payment_method: payment_method, action: :failed, payment_session: payment_session,
                     metadata: { 'failure_kind' => 'action_required' })

        expect(order.payments.failed.sole.failure_kind).to eq('action_required')
      end

      it 'keeps the refused attempt the gateway names as the failed payment reference' do
        subject.call(payment_method: payment_method, action: :failed, payment_session: payment_session,
                     metadata: { 'reference' => 'ch_refused_1' })

        expect(order.payments.failed.sole.response_code).to eq('ch_refused_1')
      end

      it "keeps the gateway's message on the failed payment" do
        subject.call(payment_method: payment_method, action: :failed, payment_session: payment_session,
                     metadata: { 'failure_kind' => 'declined', 'reason' => 'Your card was declined.' })

        expect(order.payments.failed.sole.gateway_processing_error_messages).to eq(['Your card was declined.'])
      end

      it 'records a failure the gateway gave no reason for as declined' do
        subject.call(payment_method: payment_method, action: :failed, payment_session: payment_session)

        expect(order.payments.failed.sole.failure_kind).to eq('declined')
      end

      it 'completes the session when a retry is then captured' do
        subject.call(payment_method: payment_method, action: :failed, payment_session: payment_session)
        subject.call(payment_method: payment_method, action: :captured, payment_session: payment_session.reload)

        expect(payment_session.reload).to be_completed
        expect(order.payments.failed.count).to eq(1)
        expect(order.payments.completed.count).to eq(1)
      end

      it 'records nothing more on a replayed failure' do
        subject.call(payment_method: payment_method, action: :failed, payment_session: payment_session)

        expect {
          subject.call(payment_method: payment_method, action: :failed, payment_session: payment_session.reload)
        }.not_to change { order.payments.count }
      end

      it 'does not complete the order' do
        subject.call(payment_method: payment_method, action: :failed, payment_session: payment_session)

        expect(order.reload.completed_at).to be_nil
      end
    end

    # A declined card leaves a Stripe intent payable, so the buyer pays the
    # same session again with another card. The decline stays on record as a
    # failed payment while the retry places the order.
    context 'when a declined session is paid on a retry' do
      let(:cart) { spree_carts(:ready_for_delivery) }
      let(:cart_session) do
        Spree::PaymentSessions::Bogus.create!(
          external_id: 'bogus_2',
          external_data: { 'client_secret' => 'bogus_secret_2' },
          status: 'pending',
          currency: 'USD',
          cart: cart,
          payment_method: payment_method,
          amount: cart.total
        )
      end

      before do
        subject.call(payment_method: payment_method, action: :failed, payment_session: cart_session)
      end

      it 'places the order paid, keeping the decline as a failed payment' do
        result = subject.call(payment_method: payment_method, action: :captured, payment_session: cart_session.reload)

        expect(result).to be_success
        placed_order = cart.reload.order
        expect(placed_order).to be_placed
        expect(placed_order.payment_status).to eq('paid')
        expect(placed_order.payment_total).to eq(placed_order.total)
        expect(placed_order.payments.map(&:status)).to contain_exactly('failed', 'completed')
        expect(placed_order.payments.completed.sole.response_code).to eq(cart_session.external_id)
      end

      it 'counts the decline in the failed payments report' do
        # The fixture orders were paid for as well.
        Spree::Payment.where(payment_method: spree_payment_methods(:credit_card)).delete_all
        subject.call(payment_method: payment_method, action: :captured, payment_session: cart_session.reload)

        result = Spree::Reporting::Query.new(
          store: store, params: { metrics: %w[payments_failed payments_count], dimensions: %w[payment_method] }
        ).execute

        expect(result.rows.sole[:dimensions][:payment_method]).to eq(payment_method.id)
        expect(result.rows.sole[:metrics][:payments_failed][:value]).to eq(1)
        expect(result.rows.sole[:metrics][:payments_count][:value]).to eq(1)
      end
    end

    # A shopper can be refused and pay again in the same session; the session
    # names the refused attempt by the provider's reference.
    context 'with :refused action for an attempt refused at checkout' do
      let(:refused) do
        { 'reference' => 'PSP-ATTEMPT-1', 'failure_kind' => 'source_invalid', 'reason' => 'Expired Card', 'reason_code' => '6' }
      end

      before do
        allow(payment_session).to receive(:refused_attempt_reference).and_return('PSP-ATTEMPT-1')
      end

      def refuse
        subject.call(payment_method: payment_method, action: :refused, payment_session: payment_session, metadata: refused)
      end

      it "keeps the attempt as a failed payment with the provider's reason, leaving the session open" do
        expect(refuse).to be_success

        failed = order.payments.failed.sole
        expect(failed).to have_attributes(response_code: 'PSP-ATTEMPT-1', failure_kind: 'source_invalid')
        expect(failed.metadata['gateway_processing_errors']).to eq([{ 'message' => 'Expired Card', 'code' => '6' }])
        expect(payment_session.reload).to be_pending
      end

      it 'keeps a redelivered refusal once' do
        2.times { refuse }

        expect(order.payments.failed.count).to eq(1)
      end

      it 'keeps the attempt after the shopper paid in the same session' do
        subject.call(payment_method: payment_method, action: :captured, payment_session: payment_session)

        refuse

        expect(order.payments.failed.sole.response_code).to eq('PSP-ATTEMPT-1')
        expect(order.payments.completed.count).to eq(1)
        expect(payment_session.reload).to be_completed
      end

      it 'keeps nothing when the session names no attempt' do
        allow(payment_session).to receive(:refused_attempt_reference).and_return(nil)

        refuse

        expect(order.payments.failed).to be_empty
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

      # A bank debit accepted at checkout fails days later.
      it 'fails the payment when the session says the failure names it' do
        payment_session.reload
        failure = { 'charge_id' => 'ch_123' }
        allow(payment_session).to receive(:refused_payment?).and_return(true)

        result = subject.call(payment_method: payment_method, action: :failed, payment_session: payment_session, metadata: failure)

        expect(result).to be_success
        expect(payment_session).to have_received(:refused_payment?).with(order.payments.last, failure)
        expect(order.payments.reload.last).to be_failed
        expect(order.reload.payment_state).to eq('none')
        expect(order.payments.count).to eq(1)
      end

      # Settled but not yet completed, it would keep the buyer from paying again.
      it 'retires a session still processing once its payment failed, recording no second payment' do
        payment_session.reload.update_columns(status: 'processing')
        allow(payment_session).to receive(:refused_payment?).and_return(true)

        subject.call(payment_method: payment_method, action: :failed, payment_session: payment_session, metadata: {})

        expect(payment_session.reload.status).to eq('canceled')
        expect(order.payments.count).to eq(1)
      end

      # Paid again, the money would land on the failed payment and go unrecorded.
      it 'asks the provider to cancel the session once its payment failed' do
        payment_session.reload
        allow(payment_session).to receive(:refused_payment?).and_return(true)
        allow(payment_session.payment_method).to receive(:cancel_payment_session).and_call_original

        subject.call(payment_method: payment_method, action: :failed, payment_session: payment_session, metadata: {})

        expect(payment_session.payment_method).to have_received(:cancel_payment_session).with(payment_session: payment_session)
      end

      it 'reports a provider refusal to cancel and still fails the payment' do
        payment_session.reload
        allow(payment_session).to receive(:refused_payment?).and_return(true)
        allow(payment_session.payment_method).to receive(:cancel_payment_session).and_raise(Spree::Core::GatewayError, 'already paid')
        allow(Rails.error).to receive(:report)

        result = subject.call(payment_method: payment_method, action: :failed, payment_session: payment_session, metadata: {})

        expect(result).to be_success
        expect(order.payments.reload.last).to be_failed
        expect(Rails.error).to have_received(:report).
          with(an_instance_of(Spree::Core::GatewayError), hash_including(source: 'spree.payments.webhook'))
      end

      # The provider took a retry before the cancel reached it.
      context 'when the provider takes money after the payment failed' do
        before do
          payment_session.reload.own_payment.update_columns(
            status: 'failed', metadata: { Spree::Payment::PROVIDER_REFERENCE => 'ch_failed' }
          )
          allow(Rails.error).to receive(:report)
        end

        it 'records the money, not applied to the order, and returns it' do
          result = subject.call(
            payment_method: payment_method, action: :captured, payment_session: payment_session.reload,
            metadata: { 'amount' => order.total.to_s, 'currency' => order.currency, 'reference' => 'ch_retry' }
          )

          expect(result).to be_success
          payment = order.payments.reload.last
          expect(order.payments.count).to eq(1)
          expect(payment).to be_unapplied
          expect(payment.capture_events.sum(:amount)).to eq(order.total)
          expect(payment.refunds.sum(:amount)).to eq(order.total)
          expect(payment.metadata).to include(Spree::Payment::PROVIDER_REFERENCE => 'ch_retry')
          expect(Rails.error).to have_received(:report).
            with(an_instance_of(Spree::PaymentSession::SettlementMismatch), anything)
        end

        # An earlier partial capture left it at less than the session asked.
        it 'returns all the retry took' do
          order.payments.last.update_columns(amount: order.total - 10)

          subject.call(
            payment_method: payment_method, action: :captured, payment_session: payment_session.reload,
            metadata: { 'amount' => order.total.to_s, 'currency' => order.currency, 'reference' => 'ch_retry' }
          )

          payment = order.payments.reload.last
          expect(payment.amount).to eq(order.total)
          expect(payment.refunds.sum(:amount)).to eq(order.total)
        end

        it 'leaves it failed for a report of the charge that failed' do
          subject.call(
            payment_method: payment_method, action: :captured, payment_session: payment_session.reload,
            metadata: { 'amount' => order.total.to_s, 'currency' => order.currency, 'reference' => 'ch_failed' }
          )

          expect(order.payments.reload.last).to be_failed
          expect(order.payments.last.capture_events).to be_empty
        end
      end

      it 'leaves the provider alone when the failure does not name the payment' do
        payment_session.reload
        allow(payment_session.payment_method).to receive(:cancel_payment_session)

        subject.call(payment_method: payment_method, action: :failed, payment_session: payment_session, metadata: {})

        expect(payment_session.payment_method).not_to have_received(:cancel_payment_session)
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
      let(:cart) { spree_carts(:ready_for_delivery) }
      let(:cart_session) do
        Spree::PaymentSessions::Bogus.create!(
          external_id: 'bogus_3',
          external_data: { 'client_secret' => 'bogus_secret_3' },
          status: 'pending',
          currency: 'USD',
          cart: cart,
          payment_method: payment_method,
          amount: cart.total
        )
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
      let(:cart) { spree_carts(:ready_for_delivery) }
      let(:cart_session) do
        Spree::PaymentSessions::Bogus.create!(
          external_id: 'bogus_4',
          external_data: { 'client_secret' => 'bogus_secret_4' },
          status: 'pending',
          currency: 'USD',
          cart: cart,
          payment_method: payment_method,
          amount: cart.total
        )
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

    # A double charge (SANDBOX-V2-1X): a second session paid after the
    # order was placed with the first. Its payment used to fail validation,
    # so nothing in Spree recorded the charge.
    context 'when a session pays an order already paid through another' do
      let(:cart) { spree_carts(:ready_for_delivery) }
      let(:first) do
        Spree::PaymentSessions::Bogus.create!(
          external_id: 'bogus_5',
          external_data: { 'client_secret' => 'bogus_secret_5' },
          status: 'pending',
          currency: 'USD',
          cart: cart,
          payment_method: payment_method,
          amount: cart.total
        )
      end
      let!(:second) do
        Spree::PaymentSessions::Bogus.create!(
          external_id: 'bogus_6',
          external_data: { 'client_secret' => 'bogus_secret_6' },
          status: 'pending',
          currency: 'USD',
          cart: cart,
          payment_method: payment_method,
          amount: cart.total
        )
      end
      let(:placed) { cart.reload.order }

      before do
        allow(Rails.error).to receive(:report)
        subject.call(payment_method: payment_method, action: :captured, payment_session: first)
      end

      it 'records the second payment on the order and returns it, leaving the order paid' do
        result = subject.call(payment_method: payment_method, action: :captured, payment_session: second.reload)

        expect(result).to be_success
        returned = second.reload.own_payment
        expect(returned.order).to eq(placed)
        expect(returned).to be_unapplied
        expect(returned.status).to eq('invalid')
        expect(returned.refunds.sole.amount).to eq(returned.amount)
        expect(placed.reload.payment_total).to eq(placed.total)
        expect(placed.payment_status).to eq('paid')
        expect(second).to be_canceled
      end

      it 'returns nothing twice when the webhook is delivered again' do
        subject.call(payment_method: payment_method, action: :captured, payment_session: second.reload)
        subject.call(payment_method: payment_method, action: :captured, payment_session: second.reload)

        returned = second.reload.own_payment
        expect(returned.status).to eq('invalid')
        expect(returned.refunds.count).to eq(1)
        expect(placed.payments.reload.count).to eq(2)
      end
    end

    # An item removed after the buyer pressed Pay: the gateway took more than
    # the cart now owes.
    context 'when a session pays more than its cart owes' do
      let(:cart) { spree_carts(:ready_for_delivery) }
      let(:cart_session) do
        Spree::PaymentSessions::Bogus.create!(
          external_id: 'bogus_7',
          external_data: { 'client_secret' => 'bogus_secret_7' },
          status: 'pending',
          currency: 'USD',
          cart: cart,
          payment_method: payment_method,
          amount: cart.total + 10
        )
      end

      before { allow(Rails.error).to receive(:report) }

      it 'returns the payment instead of placing the order, and frees the cart' do
        result = subject.call(payment_method: payment_method, action: :captured, payment_session: cart_session)

        expect(result).to be_success
        expect(cart.reload.completed_at).to be_nil
        expect(cart_session.reload).to be_canceled
        expect(cart_session.own_payment.status).to eq('invalid')
        expect(cart_session.own_payment.refunds.sole.amount).to eq(cart.total + 10)
        expect(cart).not_to be_completion_claimed
      end
    end

    # The session was opened while the buyer still acted for the company the
    # cart names; staff removed them before the gateway's money arrived.
    # Placing the order would keep the company's terms, so the settlement is
    # kept on the fenced cart and the failure reaches staff.
    context 'when the buyer leaves the company the cart names before the payment settles' do
      let(:customer) { spree_customers(:jane) }
      let(:company) { Spree::Company.create!(name: 'Acme Corp 1', store: store) }
      let!(:membership) { Spree::CompanyMembership.create!(company: company, customer: customer) }
      let(:cart) { spree_carts(:ready_for_delivery).tap { |cart| cart.update!(customer: customer) } }
      let(:cart_session) do
        Spree::PaymentSessions::Bogus.create!(
          external_id: 'bogus_8',
          external_data: { 'client_secret' => 'bogus_secret_8' },
          status: 'pending',
          currency: 'USD',
          cart: cart,
          payment_method: payment_method,
          amount: cart.total
        )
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
