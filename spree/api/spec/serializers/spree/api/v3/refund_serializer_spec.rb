# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Spree::Api::V3::RefundSerializer do
  use_record_fixtures

  let(:store) { @default_store }
  let(:payment) do
    Spree::Payment.create!(
      order: spree_orders(:placed),
      payment_method: spree_payment_methods(:credit_card),
      source: spree_credit_cards(:ready_to_ship),
      response_code: 'BGS-1',
      amount: 100,
      status: 'completed'
    )
  end
  let(:refund) do
    Spree::Refund.create!(
      transaction_id: 'refund-1',
      reason: Spree::RefundReason.create!(name: 'Goodwill 1'),
      status: 'completed',
      payment: payment,
      amount: 10
    )
  end
  let(:base_params) { { store: store, currency: 'USD' } }

  subject { described_class.new(refund, params: base_params).to_h }

  it 'includes all expected attributes' do
    expect(subject.keys).to match_array(%w[
      id amount transaction_id payment_id refund_reason_id originator_id originator_type reimbursement_id
    ])
  end

  context 'when the refund was issued for a return' do
    let(:return_record) do
      fulfillment_item = spree_orders(:shipped).fulfillment_items.first
      Spree::Return.create!(
        order: spree_orders(:shipped), store: store, stock_location: spree_stock_locations(:warehouse),
        status: 'received', approved_at: 1.day.ago, received_at: Time.current,
        return_line_items: [
          Spree::ReturnLineItem.new(
            fulfillment_item: fulfillment_item, line_item: fulfillment_item.line_item, variant: fulfillment_item.variant, quantity: 1,
            received_quantity: 1
          )
        ]
      )
    end
    let(:refund) do
      Spree::Refund.create!(
        transaction_id: 'refund-2',
        reason: Spree::RefundReason.create!(name: 'Goodwill 2'),
        status: 'completed',
        payment: payment,
        amount: 10,
        originator: return_record
      )
    end

    it 'names what triggered it' do
      expect(subject['originator_id']).to eq(return_record.prefixed_id)
      expect(subject['originator_type']).to eq('return')
    end
  end

  it 'keeps the deprecated reimbursement_id, always null, until 6.5' do
    expect(subject['reimbursement_id']).to be_nil
    expect(Spree::Api::V3::Admin::RefundSerializer.new(refund, params: base_params).to_h).not_to have_key('reimbursement_id')
  end

  it 'returns the prefixed id' do
    expect(subject['id']).to eq(refund.prefixed_id)
  end

  it 'returns amount as string' do
    expect(subject['amount']).to eq('10.00')
  end

  it 'returns prefixed payment_id' do
    expect(subject['payment_id']).to eq(refund.payment.prefixed_id)
  end
end
