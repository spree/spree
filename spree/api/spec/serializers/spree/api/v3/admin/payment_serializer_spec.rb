# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Spree::Api::V3::Admin::PaymentSerializer do
  use_record_fixtures

  let(:store) { @default_store }
  let(:payment) do
    Spree::Payment.create!(
      order: spree_orders(:placed),
      payment_method: spree_payment_methods(:credit_card),
      source: spree_credit_cards(:ready_to_ship),
      amount: 45.75,
      response_code: 'BGS-1',
      status: 'requested'
    )
  end

  subject(:payload) { described_class.new(payment, params: { store: store, currency: 'USD' }).to_h }

  it 'names a requested capture' do
    Spree::PaymentCaptureEvent.create!(payment: payment, amount: 10, status: 'requested', transaction_id: 'capture-1')

    expect(payload).to include('status' => 'requested', 'requested_action' => 'capture')
  end

  it 'names a requested void' do
    expect(payload['requested_action']).to eq('void')
  end

  it 'is null for a payment that is not waiting on its provider' do
    payment.update_column(:status, 'pending')

    expect(payload['requested_action']).to be_nil
  end

  describe 'failure_category' do
    it 'names the category a failure reason belongs to' do
      payment.update_columns(status: 'failed', failure_kind: 'insufficient_funds')

      expect(payload).to include('failure_kind' => 'insufficient_funds', 'failure_category' => 'declined')
    end

    it 'names a suspected fraud as it is' do
      payment.update_columns(status: 'failed', failure_kind: 'card_testing')

      expect(payload['failure_category']).to eq('fraud_suspected')
    end

    it 'is null when no reason was recorded' do
      expect(payload['failure_category']).to be_nil
    end
  end

  describe 'refundable_amount' do
    it 'is the amount less offsets and refunds that have not failed on a completed payment' do
      payment.update_columns(status: 'completed', amount: 100)
      Spree::Refund.create!(
        transaction_id: 'refund-1',
        reason: Spree::RefundReason.create!(name: 'Goodwill 1'),
        status: 'completed',
        payment: payment,
        amount: 30
      )
      Spree::Refund.create!(
        transaction_id: 'refund-2',
        reason: Spree::RefundReason.create!(name: 'Goodwill 2'),
        payment: payment,
        amount: 50,
        status: 'failed'
      )
      Spree::Payment.create!(
        payment_method: spree_payment_methods(:credit_card),
        response_code: 'BGS-2',
        order: payment.order,
        source: payment,
        amount: -20,
        status: 'completed'
      )

      expect(payload['refundable_amount']).to eq('50.00')
    end

    it 'is zero until the payment is completed' do
      expect(payload['refundable_amount']).to eq('0.00')
    end
  end
end
