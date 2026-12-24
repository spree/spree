require 'spec_helper'

RSpec.describe Spree::PaymentSplit, type: :model do
  use_record_fixtures

  let(:store) { @default_store }
  let(:group) do
    Spree::OrderGroup.create!(
      customer: spree_customers(:jane),
      currency: 'USD',
      email: 'buyer@example.com',
      store: store
    )
  end
  # The order exists before the payment: a payment is sized against what it is
  # paying for, and an empty group is worth nothing.
  let!(:order) { spree_orders(:empty).tap { |order| order.update!(order_group: group, total: 60) } }
  let(:payment) do
    Spree::Payment.create!(
      payment_method: spree_payment_methods(:credit_card),
      source: spree_credit_cards(:ready_to_ship),
      response_code: 'BGS-1',
      order: nil,
      cart: nil,
      order_group: group,
      amount: 40
    )
  end

  describe 'one share per order and payment' do
    it 'refuses a second share for the same pair' do
      Spree::PaymentSplit.create!(
        currency: 'USD',
        authorized_amount: 10,
        captured_amount: 0,
        refunded_amount: 0,
        payment: payment,
        order: order
      )
      duplicate = Spree::PaymentSplit.new(
        currency: 'USD',
        authorized_amount: 10,
        captured_amount: 0,
        refunded_amount: 0,
        payment: payment,
        order: order
      )

      expect(duplicate).not_to be_valid
    end

    it 'allows the same order a share of a second payment' do
      Spree::PaymentSplit.create!(
        currency: 'USD',
        authorized_amount: 10,
        captured_amount: 0,
        refunded_amount: 0,
        payment: payment,
        order: order
      )
      other_payment = Spree::Payment.create!(
        payment_method: spree_payment_methods(:credit_card),
        source: spree_credit_cards(:ready_to_ship),
        response_code: 'BGS-2',
        order: nil,
        cart: nil,
        order_group: group,
        amount: 10
      )

      expect(Spree::PaymentSplit.new(
               currency: 'USD',
               authorized_amount: 10,
               captured_amount: 0,
               refunded_amount: 0,
               payment: other_payment,
               order: order
             )).to be_valid
    end
  end

  describe '#refundable_amount' do
    let(:payment) do
      Spree::Payment.create!(
        payment_method: spree_payment_methods(:credit_card),
        source: spree_credit_cards(:ready_to_ship),
        response_code: 'BGS-3',
        order: nil,
        cart: nil,
        order_group: group,
        amount: 40,
        status: 'completed'
      )
    end

    it 'reserves a requested refund and releases a failed one' do
      split = Spree::PaymentSplit.create!(
        currency: 'USD',
        refunded_amount: 0,
        payment: payment,
        order: order,
        authorized_amount: 40,
        captured_amount: 40
      )
      Spree::Refund.create!(
        transaction_id: 'refund-1',
        reason: Spree::RefundReason.create!(name: 'Goodwill 1'),
        status: 'requested',
        payment: payment,
        order: order,
        amount: 10
      )
      Spree::Refund.create!(
        transaction_id: 'refund-2',
        reason: Spree::RefundReason.create!(name: 'Goodwill 2'),
        status: 'failed',
        failure_reason: 'Refused by the provider',
        payment: payment,
        order: order,
        amount: 5
      )

      expect(split.refundable_amount).to eq(30)
    end
  end

  describe '#net_captured_amount' do
    it 'is what is left after refunds' do
      split = Spree::PaymentSplit.create!(
        currency: 'USD',
        authorized_amount: 10,
        payment: payment,
        order: order,
        captured_amount: 20,
        refunded_amount: 5
      )

      expect(split.net_captured_amount).to eq(15)
    end
  end
end
