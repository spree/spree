# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Spree::Api::V3::Admin::RefundSerializer do
  use_record_fixtures

  let(:store) { @default_store }

  def payload_for(refund)
    described_class.new(refund, params: { store: store, currency: 'USD' }).to_h
  end

  it 'exposes the status and the reason a refund failed' do
    refund = Spree::Refund.create!(
      payment: Spree::Payment.create!(order: spree_orders(:placed), payment_method: spree_payment_methods(:credit_card),
                                      source: spree_credit_cards(:ready_to_ship), amount: 45.75, response_code: 'BGS-1'),
      transaction_id: 'refund-1',
      reason: Spree::RefundReason.create!(name: 'Goodwill 1'),
      status: 'failed',
      amount: 10,
      failure_reason: 'Account closed'
    )

    expect(payload_for(refund)).to include('status' => 'failed', 'failure_reason' => 'Account closed')
  end

  it 'exposes a requested refund with no failure reason' do
    expect(payload_for(Spree::Refund.create!(
                         payment: Spree::Payment.create!(order: spree_orders(:placed), payment_method: spree_payment_methods(:credit_card),
                                                         source: spree_credit_cards(:ready_to_ship), amount: 45.75, response_code: 'BGS-2'),
                         transaction_id: 'refund-2',
                         reason: Spree::RefundReason.create!(name: 'Goodwill 2'),
                         status: 'requested',
                         amount: 10
                       ))).to include('status' => 'requested', 'failure_reason' => nil)
  end

  it 'leaves both out of the Store API' do
    store_payload = Spree::Api::V3::RefundSerializer.new(Spree::Refund.create!(
                                                           payment: Spree::Payment.create!(order: spree_orders(:placed),
                                                                                           payment_method: spree_payment_methods(:credit_card),
                                                                                           source: spree_credit_cards(:ready_to_ship),
                                                                                           amount: 45.75, response_code: 'BGS-3'),
                                                           transaction_id: 'refund-3',
                                                           reason: Spree::RefundReason.create!(name: 'Goodwill 3'),
                                                           status: 'completed',
                                                           amount: 10
                                                         ), params: { store: store, currency: 'USD' }).to_h

    expect(store_payload.keys).not_to include('status', 'failure_reason')
  end
end
