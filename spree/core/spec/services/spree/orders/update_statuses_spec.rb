require 'spec_helper'

RSpec.describe Spree::Orders::UpdateStatuses do
  use_record_fixtures

  let(:store) { @default_store }

  describe 'payment status' do
    let(:order) { spree_orders(:placed) }

    it 'rolls up an order whose only payment waits on its provider as authorized' do
      Spree::Payment.create!(
        payment_method: spree_payment_methods(:credit_card),
        source: spree_credit_cards(:ready_to_ship),
        response_code: 'BGS-1',
        order: order,
        amount: order.total,
        status: 'requested'
      )

      described_class.call(order: order)

      expect(order.reload.payment_status).to eq('authorized')
    end

    it 'counts no refund the provider has not completed' do
      payment = Spree::Payment.create!(
        payment_method: spree_payment_methods(:credit_card),
        source: spree_credit_cards(:ready_to_ship),
        response_code: 'BGS-2',
        order: order,
        amount: order.total,
        status: 'completed'
      )
      Spree::Refund.create!(
        transaction_id: 'refund-1',
        reason: Spree::RefundReason.create!(name: 'Goodwill 1'),
        status: 'requested',
        payment: payment,
        amount: 5
      )
      Spree::Refund.create!(
        transaction_id: 'refund-2',
        reason: Spree::RefundReason.create!(name: 'Goodwill 2'),
        status: 'failed',
        failure_reason: 'Refused by the provider',
        payment: payment,
        amount: 5
      )

      described_class.call(order: order)

      expect(order.reload.payment_status).to eq('paid')
    end

    it 'gives the same figures for rows written by a gateway that answers at once' do
      payment = Spree::Payment.create!(
        payment_method: spree_payment_methods(:credit_card),
        source: spree_credit_cards(:ready_to_ship),
        response_code: 'BGS-3',
        order: order,
        amount: order.total,
        status: 'completed'
      )
      Spree::Refund.create!(
        transaction_id: 'refund-3',
        reason: Spree::RefundReason.create!(name: 'Goodwill 3'),
        status: 'completed',
        payment: payment,
        amount: 5
      )

      described_class.call(order: order)

      expect(order.reload.payment_status).to eq('partially_refunded')
    end

    # A second payment Spree returned rather than keep: neither it nor its
    # refund is the order's money.
    it 'counts no refund of a payment that no longer counts' do
      Spree::Payment.create!(
        payment_method: spree_payment_methods(:credit_card),
        source: spree_credit_cards(:ready_to_ship),
        response_code: 'BGS-4',
        order: order,
        amount: order.total,
        status: 'completed'
      )
      returned = Spree::Payment.create!(
        payment_method: spree_payment_methods(:credit_card),
        source: spree_credit_cards(:ready_to_ship),
        response_code: 'BGS-5',
        order: order,
        amount: order.total,
        status: 'completed'
      )
      Spree::Refund.create!(
        transaction_id: 'refund-4',
        reason: Spree::RefundReason.create!(name: 'Goodwill 4'),
        status: 'completed',
        payment: returned,
        amount: order.total
      )
      returned.update_column(:status, 'invalid')

      described_class.call(order: order)

      expect(order.reload.payment_status).to eq('paid')
    end
  end

  describe 'fulfillment status' do
    let(:order) { spree_orders(:ready_to_ship_pair) }

    # A recalled parcel's backordered items are no longer waited on: the order
    # is described by the parcels still going out.
    it 'ignores backordered items on a canceled fulfillment' do
      backordered = order.fulfillments.first
      live = Spree::Fulfillment.create!(order: order, stock_location: backordered.stock_location, status: 'unfulfilled')
      order.line_items.last.fulfillment_items.update_all(fulfillment_id: live.id)
      backordered.fulfillment_items.update_all(status: 'backordered')
      backordered.update_columns(status: 'canceled')

      described_class.call(order: order)

      expect(order.reload.fulfillment_status).to eq('unfulfilled')
    end
  end

  # A split checkout's child reads its shares: a capture the provider has not
  # answered keeps its claim and leaves the share authorized.
  describe 'payment status of a split checkout child' do
    let(:group) do
      Spree::OrderGroup.create!(
        customer: spree_customers(:jane),
        currency: 'USD',
        email: 'buyer@example.com',
        store: store
      )
    end
    let!(:child) { Spree::Order.create!(store: store, order_group: group, customer: group.customer, total: 40) }
    let(:payment) do
      Spree::Payment.create!(
        payment_method: spree_payment_methods(:credit_card),
        source: spree_credit_cards(:ready_to_ship),
        response_code: 'BGS-6',
        order: nil,
        cart: nil,
        order_group: group,
        amount: 40,
        status: 'requested'
      )
    end

    it 'rolls up a share waiting on its provider as authorized' do
      Spree::PaymentSplit.create!(
        currency: 'USD',
        captured_amount: 0,
        refunded_amount: 0,
        payment: payment,
        order: child,
        authorized_amount: 40,
        claimed_amount: 40
      )

      described_class.call(order: child)

      expect(child.reload.payment_status).to eq('authorized')
    end
  end
end
