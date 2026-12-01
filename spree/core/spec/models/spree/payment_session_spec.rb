# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Spree::PaymentSession, type: :model do
  let(:store) { @default_store }
  let(:order) { create(:order, store: store, total: 50) }
  let(:payment_method) { create(:bogus_payment_method) }
  let(:payment_session) { create(:bogus_payment_session, order: order, payment_method: payment_method, amount: 50) }

  describe 'defaults from order' do
    it 'sets currency from order' do
      session = build(:bogus_payment_session, order: order, payment_method: payment_method,
                      external_id: 'test_123', currency: nil)
      session.valid?
      expect(session.currency).to eq(order.currency)
    end

    it 'sets customer from order user' do
      user = create(:user)
      order.update!(customer: user)
      session = create(:bogus_payment_session, order: order, payment_method: payment_method,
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

    it 'does not allow transitioning from failed' do
      payment_session.fail
      expect(payment_session.complete).to be false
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
        expired = create(:bogus_payment_session, :expired, order: order,
                         payment_method: payment_method)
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
        expired = create(:bogus_payment_session, :expired, order: order,
                         payment_method: payment_method)
        expect(described_class.not_expired).not_to include(expired)
      end
    end
  end

  describe '#settle_payment!' do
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
        create(:bogus_payment_session, order: order, payment_method: payment_method)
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
      other_method = create(:credit_card_payment_method, store: store)
      create(:payment, order: order, payment_method: other_method,
                       response_code: payment_session.external_id, amount: 10)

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
      existing = create(:payment,
                        order: order,
                        payment_method: payment_method,
                        response_code: payment_session.external_id,
                        amount: payment_session.amount)

      payment = payment_session.find_or_create_payment!

      expect(payment.id).to eq(existing.id)
    end

    # Gateways keep identifiers unique per payment method only.
    it 'does not settle onto another payment method\'s payment with the same identifier' do
      other_method = create(:credit_card_payment_method, store: store)
      other = create(:payment, order: order, payment_method: other_method,
                               response_code: payment_session.external_id, amount: 10)

      payment = payment_session.find_or_create_payment!

      expect(payment.id).not_to eq(other.id)
      expect(payment.payment_method).to eq(payment_method)
    end

    it 'returns the associated payment via has_one' do
      create(:payment,
             order: order,
             payment_method: payment_method,
             response_code: payment_session.external_id,
             amount: payment_session.amount)

      expect(payment_session.payment).to be_present
      expect(payment_session.find_or_create_payment!.id).to eq(payment_session.payment.id)
    end

    it 'handles RecordNotUnique by returning the payment a concurrent request created' do
      existing = nil
      allow(payment_session.owner.payments).to receive(:find_or_create_by!) do
        existing = create(:payment,
                          order: order,
                          payment_method: payment_method,
                          response_code: payment_session.external_id,
                          amount: payment_session.amount)
        raise ActiveRecord::RecordNotUnique
      end

      payment = payment_session.find_or_create_payment!

      expect(payment_session.owner.payments).to have_received(:find_or_create_by!)
      expect(payment.id).to eq(existing.id)
    end
  end

  describe 'racing transitions' do
    let(:session) { create(:bogus_payment_session, order: order, payment_method: payment_method, amount: 50) }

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
