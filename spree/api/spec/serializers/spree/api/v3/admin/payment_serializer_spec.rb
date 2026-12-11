# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Spree::Api::V3::Admin::PaymentSerializer do
  let(:store) { @default_store }
  let(:payment) { create(:payment, status: 'requested') }

  subject(:payload) { described_class.new(payment, params: { store: store, currency: 'USD' }).to_h }

  it 'names a requested capture' do
    create(:payment_capture_event, :requested, payment: payment)

    expect(payload).to include('status' => 'requested', 'requested_action' => 'capture')
  end

  it 'names a requested void' do
    expect(payload['requested_action']).to eq('void')
  end

  it 'is null for a payment that is not waiting on its provider' do
    payment.update_column(:status, 'pending')

    expect(payload['requested_action']).to be_nil
  end

  describe 'general_failure_kind' do
    it 'names the general kind a failure reason belongs to' do
      payment.update_columns(status: 'failed', failure_kind: 'insufficient_funds')

      expect(payload).to include('failure_kind' => 'insufficient_funds', 'general_failure_kind' => 'declined')
    end

    it 'names a suspected fraud as it is' do
      payment.update_columns(status: 'failed', failure_kind: 'card_testing')

      expect(payload['general_failure_kind']).to eq('fraud_suspected')
    end

    it 'is null when no reason was recorded' do
      expect(payload['general_failure_kind']).to be_nil
    end
  end

  describe 'refundable_amount' do
    it 'is the amount less offsets and refunds that have not failed on a completed payment' do
      payment.update_columns(status: 'completed', amount: 100)
      create(:refund, payment: payment, amount: 30)
      create(:refund, payment: payment, amount: 50, status: 'failed')
      create(:payment, order: payment.order, source: payment, amount: -20, status: 'completed')

      expect(payload['refundable_amount']).to eq('50.00')
    end

    it 'is zero until the payment is completed' do
      expect(payload['refundable_amount']).to eq('0.00')
    end
  end
end
