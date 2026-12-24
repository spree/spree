require 'spec_helper'

RSpec.describe Spree::PaymentCaptureEvent, type: :model do
  use_record_fixtures

  let(:payment) do
    Spree::Payment.create!(
      order: spree_orders(:placed),
      payment_method: spree_payment_methods(:credit_card),
      source: spree_credit_cards(:ready_to_ship),
      amount: 45.75,
      response_code: 'BGS-1',
      status: 'completed'
    )
  end
  let!(:completed) { Spree::PaymentCaptureEvent.create!(payment: payment, amount: 10) }
  let!(:unset) { Spree::PaymentCaptureEvent.create!(payment: payment, amount: 10).tap { |event| event.update_column(:status, nil) } }
  let!(:requested) { Spree::PaymentCaptureEvent.create!(payment: payment, amount: 10, status: 'requested', transaction_id: 'capture-1') }
  let!(:failed) { Spree::PaymentCaptureEvent.create!(payment: payment, amount: 10, status: 'failed') }

  describe '#status' do
    it 'reads an empty status as completed' do
      expect(unset.reload.status).to eq('completed')
      expect(unset).to be_completed
    end

    it 'saves a row with an empty status' do
      expect(unset.reload.update(amount: 5)).to be(true)
    end
  end

  describe '.completed_or_unset' do
    it 'returns completed and empty rows' do
      expect(described_class.completed_or_unset).to contain_exactly(completed, unset)
    end
  end

  describe '.not_failed' do
    it 'returns every row that has not failed' do
      expect(described_class.not_failed).to contain_exactly(completed, unset, requested)
    end
  end
end
