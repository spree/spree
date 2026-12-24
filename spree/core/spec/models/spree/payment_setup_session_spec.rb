# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Spree::PaymentSetupSession, type: :model do
  use_record_fixtures

  let(:store) { @default_store }
  let(:user) { spree_customers(:jane) }
  let(:payment_method) { Spree::Gateway::Bogus.create!(name: 'Credit Card 1') }
  let(:payment_setup_session) do
    Spree::PaymentSetupSession.create!(
      status: 'pending',
      external_id: 'seti_test_1',
      external_client_secret: 'seti_secret_1',
      customer: user,
      payment_method: payment_method
    )
  end

  describe 'validations' do
    it 'enforces unique external_id per payment_method' do
      payment_setup_session.update!(external_id: 'seti_123')
      duplicate = Spree::PaymentSetupSession.new(
        customer: spree_customers(:sam),
        status: 'pending',
        external_client_secret: 'seti_secret_2',
        payment_method: payment_method,
        external_id: 'seti_123'
      )
      expect(duplicate).not_to be_valid
      expect(duplicate.errors[:external_id]).to be_present
    end

    it 'allows same external_id on different payment methods' do
      payment_setup_session.update!(external_id: 'seti_123')
      other_pm = Spree::Gateway::Bogus.create!(name: 'Credit Card 2')
      other = Spree::PaymentSetupSession.new(
        customer: spree_customers(:sam),
        status: 'pending',
        external_client_secret: 'seti_secret_3',
        payment_method: other_pm,
        external_id: 'seti_123'
      )
      expect(other).to be_valid
    end

    it 'allows nil external_id' do
      Spree::PaymentSetupSession.create!(
        status: 'pending',
        external_client_secret: 'seti_secret_4',
        customer: user,
        payment_method: payment_method,
        external_id: nil
      )
      session2 = Spree::PaymentSetupSession.new(
        status: 'pending',
        external_client_secret: 'seti_secret_5',
        customer: user,
        payment_method: payment_method,
        external_id: nil
      )
      expect(session2).to be_valid
    end
  end

  describe 'state machine' do
    describe '#process' do
      it 'transitions from pending to processing' do
        expect(payment_setup_session.process).to be true
        expect(payment_setup_session.status).to eq('processing')
      end
    end

    describe '#complete' do
      it 'transitions from pending to completed' do
        expect(payment_setup_session.complete).to be true
        expect(payment_setup_session.status).to eq('completed')
      end

      it 'transitions from processing to completed' do
        payment_setup_session.process
        expect(payment_setup_session.complete).to be true
        expect(payment_setup_session.status).to eq('completed')
      end
    end

    describe '#fail' do
      it 'transitions from pending to failed' do
        expect(payment_setup_session.fail).to be true
        expect(payment_setup_session.status).to eq('failed')
      end

      it 'transitions from processing to failed' do
        payment_setup_session.process
        expect(payment_setup_session.fail).to be true
        expect(payment_setup_session.status).to eq('failed')
      end
    end

    describe '#cancel' do
      it 'transitions from pending to canceled' do
        expect(payment_setup_session.cancel).to be true
        expect(payment_setup_session.status).to eq('canceled')
      end
    end

    describe '#expire' do
      it 'transitions from pending to expired' do
        expect(payment_setup_session.expire).to be true
        expect(payment_setup_session.status).to eq('expired')
      end
    end

    it 'does not allow transitioning from completed' do
      payment_setup_session.complete
      expect(payment_setup_session.cancel).to be false
      expect(payment_setup_session.status).to eq('completed')
    end

    it 'completes a failed setup session whose retry the provider settled' do
      payment_setup_session.fail
      expect(payment_setup_session.complete).to be true
      expect(payment_setup_session.status).to eq('completed')
    end
  end

  describe 'scopes' do
    describe '.active' do
      it 'includes pending sessions' do
        expect(described_class.active).to include(payment_setup_session)
      end

      it 'includes processing sessions' do
        payment_setup_session.process
        expect(described_class.active).to include(payment_setup_session)
      end

      it 'excludes completed sessions' do
        payment_setup_session.complete
        expect(described_class.active).not_to include(payment_setup_session)
      end

      it 'excludes expired sessions' do
        expired = Spree::PaymentSetupSession.create!(
          external_id: 'seti_test_6',
          external_client_secret: 'seti_secret_6',
          status: 'expired',
          customer: user,
          payment_method: payment_method
        )
        expect(described_class.active).not_to include(expired)
      end
    end
  end

  describe 'events' do
    before do
      allow(Spree::Events).to receive(:enabled?).and_return(true)
      allow(Spree::Events).to receive(:publish)
    end

    describe 'state transition events' do
      it 'publishes payment_setup_session.processing on process' do
        payment_setup_session.process
        expect(Spree::Events).to have_received(:publish).with('payment_setup_session.processing', anything, anything)
      end

      it 'publishes payment_setup_session.completed on complete' do
        payment_setup_session.complete
        expect(Spree::Events).to have_received(:publish).with('payment_setup_session.completed', anything, anything)
      end

      it 'publishes payment_setup_session.failed on fail' do
        payment_setup_session.fail
        expect(Spree::Events).to have_received(:publish).with('payment_setup_session.failed', anything, anything)
      end

      it 'publishes payment_setup_session.canceled on cancel' do
        payment_setup_session.cancel
        expect(Spree::Events).to have_received(:publish).with('payment_setup_session.canceled', anything, anything)
      end

      it 'publishes payment_setup_session.expired on expire' do
        payment_setup_session.expire
        expect(Spree::Events).to have_received(:publish).with('payment_setup_session.expired', anything, anything)
      end

      it 'does not publish events when events are disabled' do
        allow(Spree::Events).to receive(:enabled?).and_return(false)

        payment_setup_session.complete

        expect(Spree::Events).not_to have_received(:publish).with('payment_setup_session.completed', anything, anything)
      end
    end
  end
end
