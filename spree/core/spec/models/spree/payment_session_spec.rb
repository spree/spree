# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Spree::PaymentSession, type: :model do
  use_record_fixtures

  let(:store) { @default_store }
  let(:order) { spree_orders(:empty).tap { |order| order.update!(total: 50) } }
  let(:payment_method) { Spree::Gateway::Bogus.create!(name: 'Credit Card 1') }
  let(:payment_session) do
    Spree::PaymentSessions::Bogus.create!(
      external_id: 'bogus_1',
      external_data: { 'client_secret' => 'bogus_secret_1' },
      status: 'pending',
      currency: 'USD',
      order: order,
      payment_method: payment_method,
      amount: 50
    )
  end

  describe 'defaults from order' do
    it 'sets currency from order' do
      session = Spree::PaymentSessions::Bogus.new(order: order, payment_method: payment_method, amount: 50,
                                                  external_id: 'test_123', currency: nil)
      session.valid?
      expect(session.currency).to eq(order.currency)
    end

    it 'sets customer from order user' do
      user = spree_customers(:jane)
      order.update!(customer: user)
      session = Spree::PaymentSessions::Bogus.create!(order: order, payment_method: payment_method, amount: 50,
                                                      external_id: 'test_456')
      expect(session.customer).to eq(user)
    end
  end

  describe 'state machine' do
    describe '#process' do
      it 'transitions from pending to processing' do
        expect(payment_session.process).to be true
        expect(payment_session.status).to eq('processing')
      end
    end

    describe '#complete' do
      it 'transitions from pending to completed' do
        expect(payment_session.complete).to be true
        expect(payment_session.status).to eq('completed')
      end

      it 'transitions from processing to completed' do
        payment_session.process
        expect(payment_session.complete).to be true
        expect(payment_session.status).to eq('completed')
      end
    end

    describe '#fail' do
      it 'transitions from pending to failed' do
        expect(payment_session.fail).to be true
        expect(payment_session.status).to eq('failed')
      end

      it 'transitions from processing to failed' do
        payment_session.process
        expect(payment_session.fail).to be true
        expect(payment_session.status).to eq('failed')
      end

      it 'records the attempt as a failed payment without the gateway identifier' do
        expect { payment_session.fail }.to change { payment_session.owner.payments.failed.count }.by(1)

        failed_payment = payment_session.owner.payments.failed.sole
        expect(failed_payment).to have_attributes(payment_method: payment_session.payment_method,
                                                  amount: payment_session.amount, response_code: nil)
        expect(payment_session.reload.own_payment).to be_nil
      end

      it 'keeps the failed payment on the order a cart completion moved the session to meanwhile' do
        cart = Spree::Cart.create!(currency: 'USD', store: store, total: 50)
        session = Spree::PaymentSessions::Bogus.create!(
          external_id: 'bogus_2',
          external_data: { 'client_secret' => 'bogus_secret_2' },
          status: 'pending',
          currency: 'USD',
          order: cart,
          payment_method: payment_method,
          amount: 50
        )
        session.owner # loaded as the cart, as a job holding the session would have it
        described_class.where(id: session.id).update_all(cart_id: nil, order_id: order.id)

        session.record_refused_attempt('PSP-MOVED-1')

        expect(order.payments.failed.sole.response_code).to eq('PSP-MOVED-1')
        expect(Spree::Payment.unscoped.where(cart_id: cart.id)).to be_empty
      end

      it 'records why the provider declined' do
        payment_session.fail(failure_kind: :source_invalid)

        expect(payment_session.owner.payments.failed.sole.failure_kind).to eq('source_invalid')
      end

      it "keeps the provider's message on the failed payment for staff" do
        payment_session.fail(failure_kind: :declined, reason: 'Your card has insufficient funds.')

        expect(payment_session.owner.payments.failed.sole.gateway_processing_error_messages).to eq(['Your card has insufficient funds.'])
      end

      it "keeps the provider's code beside its message" do
        payment_session.fail(failure_kind: :insufficient_funds, reason: 'Your card has insufficient funds.', reason_code: 'insufficient_funds')

        expect(payment_session.owner.payments.failed.sole.metadata['gateway_processing_errors']).
          to eq([{ 'message' => 'Your card has insufficient funds.', 'code' => 'insufficient_funds' }])
      end

      it 'keeps a refusal the provider reports again under the same reference once' do
        payment_session.fail(reference: 'PSP-1')
        payment_session.record_refused_attempt('PSP-1', failure_kind: :declined)
        payment_session.record_refused_attempt('PSP-2', failure_kind: :declined)

        expect(payment_session.owner.payments.failed.pluck(:response_code)).to contain_exactly('PSP-1', 'PSP-2')
      end

      it 'keeps no message when the provider gave none' do
        payment_session.fail

        expect(payment_session.owner.payments.failed.sole.metadata).not_to have_key(Spree::Payment::GATEWAY_PROCESSING_ERRORS_METADATA_KEY)
      end

      it 'records a decline the provider gave no known reason for as declined' do
        payment_session.fail(failure_kind: 'unexpected')
        other_session = Spree::PaymentSessions::Bogus.create!(
          external_id: 'bogus_3',
          external_data: { 'client_secret' => 'bogus_secret_3' },
          status: 'pending',
          currency: 'USD',
          order: order,
          payment_method: payment_method,
          amount: 50
        )
        other_session.fail

        expect(order.payments.failed.pluck(:failure_kind)).to eq(%w[declined declined])
      end

      it 'still fails the session when the payment cannot be recorded' do
        allow_any_instance_of(Spree::Payment).to receive(:save!).and_raise(ActiveRecord::StatementInvalid, 'boom')
        expect(Rails.error).to receive(:report).with(instance_of(ActiveRecord::StatementInvalid), hash_including(source: 'spree.payments'))

        expect(payment_session.fail).to be true
        expect(payment_session.reload.status).to eq('failed')
      end

      it 'records nothing when the session cannot fail' do
        payment_session.complete

        expect { payment_session.fail }.not_to change { Spree::Payment.count }
      end
    end

    describe '#cancel' do
      it 'transitions from pending to canceled' do
        expect(payment_session.cancel).to be true
        expect(payment_session.status).to eq('canceled')
      end

      it 'transitions from failed to canceled' do
        payment_session.fail
        expect(payment_session.cancel).to be true
        expect(payment_session.status).to eq('canceled')
      end
    end

    describe '#cancel_returned' do
      it 'cancels a completed session whose payment was returned' do
        payment_session.complete

        expect(payment_session.cancel_returned).to be true
        expect(payment_session.reload.status).to eq('canceled')
      end

      it 'publishes payment_session.canceled' do
        expect(payment_session).to receive(:publish_event).with('payment_session.canceled')

        payment_session.cancel_returned
      end

      it 'leaves an expired session as it is' do
        payment_session.expire

        expect(payment_session.cancel_returned).to be false
        expect(payment_session.reload.status).to eq('expired')
      end
    end

    describe '#expire' do
      it 'transitions from pending to expired' do
        expect(payment_session.expire).to be true
        expect(payment_session.status).to eq('expired')
      end
    end

    it 'does not allow transitioning from completed' do
      payment_session.complete
      expect(payment_session.cancel).to be false
      expect(payment_session.status).to eq('completed')
    end

    it 'completes a failed session whose retry the provider settled' do
      payment_session.fail
      expect(payment_session.complete).to be true
      expect(payment_session.status).to eq('completed')
    end

    it 'does not expire or fail a failed session again' do
      payment_session.fail
      expect(payment_session.expire).to be false
      expect(payment_session.fail).to be false
      expect(payment_session.status).to eq('failed')
    end
  end

  describe 'scopes' do
    describe '.active' do
      it 'includes pending sessions' do
        expect(described_class.active).to include(payment_session)
      end

      it 'includes processing sessions' do
        payment_session.process
        expect(described_class.active).to include(payment_session)
      end

      it 'excludes completed sessions' do
        payment_session.complete
        expect(described_class.active).not_to include(payment_session)
      end

      it 'excludes expired sessions' do
        expired = Spree::PaymentSessions::Bogus.create!(
          order: order,
          payment_method: payment_method,
          amount: 50,
          external_id: 'bogus_expired',
          status: 'expired',
          expires_at: 1.hour.ago
        )
        expect(described_class.active).not_to include(expired)
      end
    end

    describe '.not_expired' do
      it 'includes sessions without expires_at' do
        expect(described_class.not_expired).to include(payment_session)
      end

      it 'includes sessions with future expires_at' do
        payment_session.update!(expires_at: 1.hour.from_now)
        expect(described_class.not_expired).to include(payment_session)
      end

      it 'excludes sessions with past expires_at' do
        expired = Spree::PaymentSessions::Bogus.create!(
          order: order,
          payment_method: payment_method,
          amount: 50,
          external_id: 'bogus_expired',
          status: 'expired',
          expires_at: 1.hour.ago
        )
        expect(described_class.not_expired).not_to include(expired)
      end
    end
  end

  describe '#settle_payment!' do
    # Every gateway reports what its provider took the same way, and the
    # session checks it the same way.
    context 'when the provider reports what it took' do
      before { allow(Rails.error).to receive(:report) }

      it 'applies a payment for what the session asked, and keeps its reference' do
        payment = payment_session.settle_payment!(
          captured: true, metadata: { 'amount' => '50.0', 'currency' => order.currency.downcase, 'reference' => 'ch_1' }
        )

        expect(payment).not_to be_unapplied
        expect(payment.metadata).to eq(Spree::Payment::PROVIDER_REFERENCE => 'ch_1')
        expect(Rails.error).not_to have_received(:report)
      end

      it 'records another amount at what was taken, not applied, and reports it once' do
        payment = payment_session.settle_payment!(captured: true, metadata: { 'amount' => '55.0', 'currency' => order.currency })
        payment_session.settle_payment!(captured: true, metadata: { 'amount' => '55.0', 'currency' => order.currency })

        expect(payment).to be_unapplied
        expect(payment.amount).to eq(55)
        expect(Rails.error).to have_received(:report).once.
          with(having_attributes(class: described_class::SettlementMismatch, message: /took 55.0 USD for 50.0 USD/), anything)
      end

      it 'does not apply an amount it cannot read' do
        payment = payment_session.settle_payment!(captured: true, metadata: { 'amount' => 'n/a', 'currency' => order.currency })

        expect(payment).to be_unapplied
        expect(payment.amount).to eq(50)
      end

      # A provider can report a payment it has only received without an
      # amount, and the amount with the report that settles it.
      context 'when the payment was recorded before the provider named an amount' do
        let!(:payment) { payment_session.settle_payment!(captured: false, metadata: { 'reference' => 'psp_1' }) }

        it 'returns it when the settling report is for another amount' do
          payment_session.settle_payment!(captured: true, metadata: { 'amount' => '55.0', 'currency' => order.currency })

          expect(payment.reload).to be_unapplied
          expect(payment.amount).to eq(55)
          expect(Rails.error).to have_received(:report).once.
            with(an_instance_of(described_class::SettlementMismatch), anything)
        end

        it 'leaves it alone for a report about another charge or authorization' do
          payment_session.settle_payment!(captured: false, metadata: { 'amount' => '49.0', 'currency' => order.currency, 'reference' => 'psp_old' })

          expect(payment.reload).not_to be_unapplied
          expect(payment.amount).to eq(50)
          expect(Rails.error).not_to have_received(:report)
        end

        # Captured at the provider, possibly for less than was authorized.
        it 'records a capture taken from the authorization it holds at what was captured' do
          payment_session.settle_payment!(
            captured: true,
            metadata: { 'amount' => '40.0', 'currency' => order.currency, 'reference' => 'cap_1', 'authorization' => 'psp_1' }
          )

          expect(payment.reload).to be_completed
          expect(payment).not_to be_unapplied
          expect(payment.amount).to eq(40)
          expect(payment.capture_events.sum(:amount)).to eq(40)
          expect(Rails.error).not_to have_received(:report)
        end

        # A provider can allow capturing more than was authorized.
        it 'returns a capture from the authorization it holds for more than the session asked' do
          payment_session.settle_payment!(
            captured: true,
            metadata: { 'amount' => '57.5', 'currency' => order.currency, 'reference' => 'cap_1', 'authorization' => 'psp_1' }
          )

          expect(payment.reload).to be_unapplied
          expect(payment.amount).to eq(57.5)
          expect(Rails.error).to have_received(:report).once.
            with(an_instance_of(described_class::SettlementMismatch), anything)
        end

        # A capture can still be declined after the provider took it as pending.
        it 'takes a decline of the capture taken from the authorization it holds as its own' do
          payment_session.settle_payment!(
            captured: false,
            metadata: { 'amount' => '50.0', 'currency' => order.currency, 'reference' => 'cap_1', 'authorization' => 'psp_1' }
          )

          expect(payment_session.refused_payment?(payment.reload, 'reference' => 'cap_1')).to be(true)
          expect(payment_session.refused_payment?(payment, 'reference' => 'psp_1')).to be(true)
          expect(payment_session.refused_payment?(payment, 'reference' => 'cap_other')).to be(false)
        end

        it 'keeps it when the settling report matches' do
          payment_session.settle_payment!(captured: true, metadata: { 'amount' => '50.0', 'currency' => order.currency })

          expect(payment.reload).not_to be_unapplied
          expect(payment).to be_completed
        end
      end

      # Spree holds no amount in that currency, so staff refund it by hand.
      it 'records another currency, not applied, at the amount the session asked' do
        payment = payment_session.settle_payment!(captured: true, metadata: { 'amount' => '46.0', 'currency' => 'eur' })

        expect(payment).to be_unapplied
        expect(payment.amount).to eq(50)
        expect(payment.metadata).to include(Spree::Payment::PROVIDER_CURRENCY => 'EUR')
      end
    end

    context 'when the funds are captured' do
      it 'creates the payment and completes it with a capture event' do
        payment = payment_session.settle_payment!(captured: true)

        expect(payment).to be_completed
        expect(payment.capture_events.sum(:amount)).to eq(payment.amount)
        expect(payment.response_code).to eq(payment_session.external_id)
      end
    end

    context 'when the funds are only authorized' do
      it 'creates the payment and pends it' do
        payment = payment_session.settle_payment!(captured: false)

        expect(payment).to be_pending
        expect(payment.capture_events).to be_empty
      end
    end

    context 'when the session names the capture' do
      it 'writes the reference on a completed capture event' do
        allow(payment_session).to receive(:capture_reference_for_settlement).and_return('PSP123')

        payment = payment_session.settle_payment!(captured: true)

        expect(payment.capture_events.sole).to have_attributes(status: 'completed', transaction_id: 'PSP123')
      end

      it 'names none by default' do
        payment = payment_session.settle_payment!(captured: true)

        expect(payment.capture_events.sole.transaction_id).to be_nil
      end
    end

    context 'when the payment is waiting on its provider' do
      it 'leaves it alone' do
        payment = payment_session.settle_payment!(captured: false)
        payment.update!(status: 'requested')

        payment_session.settle_payment!(captured: true)

        expect(payment.reload).to be_requested
        expect(payment.capture_events).to be_empty
      end
    end

    # A report delivered again after Spree returned the payment must not
    # count its money again.
    %w[invalid void].each do |status|
      context "when the payment is #{status}" do
        it 'leaves it alone' do
          payment = payment_session.settle_payment!(captured: false)
          payment.update_column(:status, status)

          payment_session.settle_payment!(captured: true)

          expect(payment.reload.status).to eq(status)
          expect(payment.capture_events).to be_empty
        end
      end
    end

    context 'when the payment is already completed' do
      it 'leaves it untouched without a duplicate capture event' do
        first_settlement = payment_session.settle_payment!(captured: true)

        expect { payment_session.settle_payment!(captured: true) }.
          not_to change { first_settlement.reload.capture_events.count }
      end
    end

    # The storefront confirm and the gateway webhook can race; the completed?
    # guard alone is check-then-act, so settlement must hold the owner's row
    # lock for the capture event to be recorded exactly once.
    it 'settles under the owner row lock' do
      expect(payment_session.owner).to receive(:with_lock).and_call_original

      payment_session.settle_payment!(captured: true)
    end
  end

  describe '#refused_payment?' do
    it 'takes a failure of the charge the payment settled with as its own' do
      payment = payment_session.settle_payment!(captured: false, metadata: { 'reference' => 'ch_debit_1' })

      expect(payment_session.refused_payment?(payment, 'reference' => 'ch_debit_1')).to be(true)
    end

    # A decline of an earlier attempt on the same session can arrive late.
    it 'does not take a failure of another charge as its own' do
      payment = payment_session.settle_payment!(captured: false, metadata: { 'reference' => 'ch_debit_1' })

      expect(payment_session.refused_payment?(payment, 'reference' => 'ch_earlier_1')).to be(false)
    end

    it 'refuses no payment that settled without a reference' do
      payment = payment_session.settle_payment!(captured: false)

      expect(payment_session.refused_payment?(payment, 'reference' => '')).to be(false)
    end
  end

  describe '#amount_in_cents' do
    it 'returns amount in cents' do
      payment_session.update!(amount: 99.99)
      expect(payment_session.amount_in_cents).to eq(9999)
    end
  end

  describe '#expired?' do
    it 'returns false when expires_at is nil' do
      expect(payment_session.expired?).to be false
    end

    it 'returns false when expires_at is in the future' do
      payment_session.update!(expires_at: 1.hour.from_now)
      expect(payment_session.expired?).to be false
    end

    it 'returns true when expires_at is in the past' do
      payment_session.update!(expires_at: 1.hour.ago)
      expect(payment_session.expired?).to be true
    end
  end

  describe 'events' do
    before do
      allow(Spree::Events).to receive(:enabled?).and_return(true)
      allow(Spree::Events).to receive(:publish)
    end

    describe 'lifecycle events' do
      it 'publishes payment_session.created on create' do
        payment_session
        expect(Spree::Events).to have_received(:publish).with('payment_session.created', anything, anything)
      end

      it 'publishes payment_session.updated on update' do
        payment_session.update!(amount: 75)
        expect(Spree::Events).to have_received(:publish).with('payment_session.updated', anything, anything)
      end
    end

    describe 'state transition events' do
      it 'publishes payment_session.processing on process' do
        payment_session.process
        expect(Spree::Events).to have_received(:publish).with('payment_session.processing', anything, anything)
      end

      it 'publishes payment_session.completed on complete' do
        payment_session.complete
        expect(Spree::Events).to have_received(:publish).with('payment_session.completed', anything, anything)
      end

      it 'publishes payment_session.failed on fail' do
        payment_session.fail
        expect(Spree::Events).to have_received(:publish).with('payment_session.failed', anything, anything)
      end

      it 'publishes payment_session.canceled on cancel' do
        payment_session.cancel
        expect(Spree::Events).to have_received(:publish).with('payment_session.canceled', anything, anything)
      end

      it 'publishes payment_session.expired on expire' do
        payment_session.expire
        expect(Spree::Events).to have_received(:publish).with('payment_session.expired', anything, anything)
      end

      it 'does not publish events when events are disabled' do
        allow(Spree::Events).to receive(:enabled?).and_return(false)

        payment_session.complete

        expect(Spree::Events).not_to have_received(:publish).with('payment_session.completed', anything, anything)
      end
    end
  end

  describe '#own_payment' do
    it 'finds the payment settled from the session' do
      payment = payment_session.find_or_create_payment!

      expect(payment_session.own_payment).to eq(payment)
    end

    it 'ignores a payment under another method carrying the same identifier' do
      other_method = Spree::Gateway::Bogus.create!(name: 'Credit Card 2', store: store)
      Spree::Payment.create!(
        source: spree_credit_cards(:ready_to_ship),
        order: order,
        payment_method: other_method,
        response_code: payment_session.external_id,
        amount: 10
      )

      expect(payment_session.own_payment).to be_nil
    end
  end

  describe '#find_or_create_payment!' do
    it 'creates a payment record for the order' do
      payment = payment_session.find_or_create_payment!

      expect(payment).to be_persisted
      expect(payment.order).to eq(order)
      expect(payment.payment_method).to eq(payment_method)
      expect(payment.response_code).to eq(payment_session.external_id)
      expect(payment.amount).to eq(payment_session.amount)
    end

    it 'returns existing payment if already present' do
      existing = Spree::Payment.create!(
        source: spree_credit_cards(:ready_to_ship),
        order: order,
        payment_method: payment_method,
        response_code: payment_session.external_id,
        amount: payment_session.amount
      )

      payment = payment_session.find_or_create_payment!

      expect(payment.id).to eq(existing.id)
    end

    # Gateways keep identifiers unique per payment method only.
    it 'does not settle onto another payment method\'s payment with the same identifier' do
      other_method = Spree::Gateway::Bogus.create!(name: 'Credit Card 2', store: store)
      other = Spree::Payment.create!(
        source: spree_credit_cards(:ready_to_ship),
        order: order,
        payment_method: other_method,
        response_code: payment_session.external_id,
        amount: 10
      )

      payment = payment_session.find_or_create_payment!

      expect(payment.id).not_to eq(other.id)
      expect(payment.payment_method).to eq(payment_method)
    end

    it 'returns the associated payment via has_one' do
      Spree::Payment.create!(
        source: spree_credit_cards(:ready_to_ship),
        order: order,
        payment_method: payment_method,
        response_code: payment_session.external_id,
        amount: payment_session.amount
      )

      expect(payment_session.payment).to be_present
      expect(payment_session.find_or_create_payment!.id).to eq(payment_session.payment.id)
    end

    context 'when the owner owes less than the session took' do
      # The gateway already took the money, so it has to be on record to be
      # returned.
      it 'records the payment anyway and marks it unapplied' do
        Spree::Payment.create!(
          payment_method: spree_payment_methods(:credit_card),
          source: spree_credit_cards(:ready_to_ship),
          response_code: 'BGS-5',
          order: order,
          amount: 30,
          status: 'completed'
        )

        payment = payment_session.find_or_create_payment!

        expect(payment).to be_persisted
        expect(payment.amount).to eq(50)
        expect(payment).to be_unapplied
      end

      # A manually captured order is paid by an authorisation alone.
      it 'counts an authorised payment as paying the owner' do
        Spree::Payment.create!(
          payment_method: spree_payment_methods(:credit_card),
          source: spree_credit_cards(:ready_to_ship),
          response_code: 'BGS-6',
          order: order,
          amount: 50,
          status: 'pending'
        )

        expect(payment_session.find_or_create_payment!).to be_unapplied
      end

      it 'counts what was refunded from another payment as still owed' do
        paid = Spree::Payment.create!(
          payment_method: spree_payment_methods(:credit_card),
          source: spree_credit_cards(:ready_to_ship),
          response_code: 'BGS-7',
          order: order,
          amount: 50,
          status: 'completed'
        )
        Spree::Refund.create!(
          transaction_id: 'refund-1',
          reason: Spree::RefundReason.create!(name: 'Goodwill 1'),
          status: 'completed',
          payment: paid,
          amount: 50
        )

        expect(payment_session.find_or_create_payment!).not_to be_unapplied
      end

      it 'does not count a failed or void payment' do
        Spree::Payment.create!(
          payment_method: spree_payment_methods(:credit_card),
          source: spree_credit_cards(:ready_to_ship),
          response_code: 'BGS-8',
          order: order,
          amount: 50,
          status: 'void'
        )

        expect(payment_session.find_or_create_payment!).not_to be_unapplied
      end

      # Its return may still be on its way; the buyer who paid again keeps this one.
      it 'does not count a payment Spree is returning' do
        Spree::Payment.create!(
          payment_method: spree_payment_methods(:credit_card),
          source: spree_credit_cards(:ready_to_ship),
          response_code: 'BGS-9',
          order: order,
          amount: 50,
          status: 'completed'
        ).mark_unapplied!

        expect(payment_session.find_or_create_payment!).not_to be_unapplied
      end

      it 'marks any payment of a canceled order' do
        order.update_columns(status: 'canceled')

        expect(payment_session.find_or_create_payment!).to be_unapplied
      end
    end

    # The buyer started paying another way, then paid through the session,
    # whose payment replaces that attempt.
    it 'does not count a checkout payment on the cart the new payment replaces' do
      cart = Spree::Cart.create!(currency: 'USD', store: store, total: 50)
      Spree::Payment.create!(
        payment_method: spree_payment_methods(:credit_card),
        source: spree_credit_cards(:ready_to_ship),
        response_code: 'BGS-10',
        cart: cart,
        amount: 50,
        status: 'checkout'
      )
      session = Spree::PaymentSessions::Bogus.create!(
        external_id: 'bogus_4',
        external_data: { 'client_secret' => 'bogus_secret_4' },
        status: 'pending',
        currency: 'USD',
        order: cart,
        payment_method: payment_method,
        amount: 50
      )

      expect(session.find_or_create_payment!).not_to be_unapplied
    end

    it 'does not mark a payment the owner still owes' do
      expect(payment_session.find_or_create_payment!).not_to be_unapplied
    end

    # The cart changed currency after the session opened: the session's
    # amount is in a currency its owner no longer charges in.
    it 'marks a payment taken in another currency than the owner\'s' do
      payment_session.update_columns(currency: 'JPY')

      expect(payment_session.find_or_create_payment!).to be_unapplied
    end

    it 'does not mark a payment whose currency differs from the owner\'s only in case' do
      payment_session.update_columns(currency: order.currency.downcase)

      expect(payment_session.find_or_create_payment!).not_to be_unapplied
    end

    # A split checkout moves the payments of the order its sessions point at
    # onto the order group.
    context 'when the order was placed in a split checkout' do
      let(:group) do
        Spree::OrderGroup.create!(customer: spree_customers(:jane), currency: 'USD', email: 'buyer@example.com', store: store).tap do |group|
          spree_orders(:unpacked, :other_unpacked).each { |order| order.update!(order_group: group) }
        end
      end
      let(:child) { group.orders.first.tap { |order| order.update_columns(status: 'placed', completed_at: Time.current) } }
      let(:payment_session) do
        Spree::PaymentSessions::Bogus.create!(
          external_id: 'bogus_5',
          external_data: { 'client_secret' => 'bogus_secret_5' },
          status: 'pending',
          currency: 'USD',
          order: child,
          payment_method: payment_method,
          amount: 50
        )
      end

      before { group.orders.each { |order| order.update_columns(total: 25) } }

      it 'finds the payment the group holds rather than recording a second one' do
        claimed = Spree::Payment.create!(
          source: spree_credit_cards(:ready_to_ship),
          order_group: group,
          payment_method: payment_method,
          response_code: payment_session.external_id,
          amount: 50,
          status: 'completed'
        )

        expect(payment_session.own_payment).to eq(claimed)
        expect(payment_session.find_or_create_payment!).to eq(claimed)
        expect(Spree::Payment.where(response_code: payment_session.external_id).count).to eq(1)
      end

      # Its sessions may sit on different orders of the group.
      it 'settles under the group lock' do
        expect_any_instance_of(Spree::OrderGroup).to receive(:lock!).and_call_original

        payment_session.settle_payment!(captured: true)
      end

      it 'marks a payment of another session the group has already been paid for' do
        Spree::Payment.create!(
          source: spree_credit_cards(:ready_to_ship),
          order_group: group,
          payment_method: payment_method,
          response_code: 'GROUP-PAID',
          amount: 50,
          status: 'completed'
        )

        payment = payment_session.find_or_create_payment!

        expect(payment).to be_unapplied
        expect(payment.order_group).to eq(group)
      end
    end

    it 'handles RecordNotUnique by returning the payment a concurrent request created' do
      existing = nil
      allow(payment_session.owner.payments).to receive(:find_or_create_by!) do
        existing = Spree::Payment.create!(
          source: spree_credit_cards(:ready_to_ship),
          order: order,
          payment_method: payment_method,
          response_code: payment_session.external_id,
          amount: payment_session.amount
        )
        raise ActiveRecord::RecordNotUnique
      end

      payment = payment_session.find_or_create_payment!

      expect(payment_session.owner.payments).to have_received(:find_or_create_by!)
      expect(payment.id).to eq(existing.id)
    end
  end

  describe 'racing transitions' do
    let(:session) do
      Spree::PaymentSessions::Bogus.create!(
        external_id: 'bogus_6',
        external_data: { 'client_secret' => 'bogus_secret_6' },
        status: 'pending',
        currency: 'USD',
        order: order,
        payment_method: payment_method,
        amount: 50
      )
    end

    # The webhook and the customer's synchronous return race by design;
    # the loser of the row lock must land as a no-op false with no event.
    it 'lets exactly one of two racing writers complete the session' do
      stale = Spree::PaymentSession.find(session.id)
      expect(session.complete).to be(true)

      events = []
      allow(stale).to receive(:publish_event) { |name| events << name }

      expect(stale.complete).to be(false)
      expect(events).to be_empty
      expect(stale.reload).to be_completed
    end

    it 'refuses to fail a session that already completed' do
      Spree::PaymentSession.find(session.id).complete

      expect(session.fail).to be(false)
      expect(session.reload).to be_completed
    end
  end
end
