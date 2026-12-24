# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Spree::Payment::CustomEvents do
  use_record_fixtures

  let(:order) { spree_orders(:draft) }
  let(:payment) do
    Spree::Payment.create!(
      payment_method: spree_payment_methods(:credit_card),
      source: spree_credit_cards(:ready_to_ship),
      amount: 45.75,
      response_code: 'BGS-1',
      order: order,
      status: 'pending'
    )
  end

  before do
    allow(Spree::Events).to receive(:enabled?).and_return(true)
    allow(Spree::Events).to receive(:publish)
  end

  describe 'payment.paid event' do
    it 'does not publish payment.paid when state changes to something other than completed' do
      payment.update!(status: 'processing')

      expect(Spree::Events).not_to have_received(:publish).with('payment.paid', anything, anything)
    end

    it 'does not publish when events are disabled' do
      allow(Spree::Events).to receive(:enabled?).and_return(false)

      payment.update!(status: 'completed')

      expect(Spree::Events).not_to have_received(:publish).with('payment.paid', anything, anything)
    end
  end

  describe 'order.paid event' do
    it 'publishes order.paid when payment completes and order is fully paid' do
      payment.update!(amount: order.total)

      payment.update!(status: 'completed')

      expect(Spree::Events).to have_received(:publish).with('payment.paid', anything, anything)
      expect(Spree::Events).to have_received(:publish).with('order.paid', anything, anything)
    end

    it 'does not count a refund the provider has not completed as given back' do
      payment.update_columns(amount: order.total)
      Spree::Refund.create!(
        transaction_id: 'refund-1',
        reason: Spree::RefundReason.create!(name: 'Goodwill 1'),
        status: 'requested',
        payment: payment,
        amount: 1
      )
      Spree::Refund.create!(
        transaction_id: 'refund-2',
        reason: Spree::RefundReason.create!(name: 'Goodwill 2'),
        status: 'failed',
        failure_reason: 'Refused by the provider',
        payment: payment,
        amount: 1
      )

      payment.update!(status: 'completed')

      expect(Spree::Events).to have_received(:publish).with('order.paid', anything, anything)
    end

    it 'does not publish order.paid when order still has outstanding balance' do
      payment.update!(amount: order.total - 1)

      payment.update!(status: 'completed')

      expect(Spree::Events).to have_received(:publish).with('payment.paid', anything, anything)
      expect(Spree::Events).not_to have_received(:publish).with('order.paid', anything, anything)
    end
  end
end
