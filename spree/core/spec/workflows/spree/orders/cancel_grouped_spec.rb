require 'spec_helper'

# Cancelling one order of a split checkout must give back that order's money
# and nothing else: the payment is shared, so releasing it wholesale would
# un-pay the sellers still shipping.
RSpec.describe Spree::Orders::Cancel, 'an order placed in a split checkout' do
  use_record_fixtures

  let(:store) { @default_store }
  let(:seller) { spree_sellers(:northwind) }
  let(:group) do
    Spree::OrderGroup.create!(
      customer: spree_customers(:jane),
      currency: 'USD',
      email: 'buyer@example.com',
      store: store
    )
  end

  let!(:seller_order) do
    spree_orders(:empty).tap do |order|
      order.update!(order_group: group, seller: seller, total: 40, status: 'placed', completed_at: Time.current)
    end
  end
  let!(:first_party_order) do
    spree_orders(:other_empty).tap do |order|
      order.update!(order_group: group, total: 60, status: 'placed', completed_at: Time.current)
    end
  end

  let(:payment) do
    Spree::Payment.create!(
      payment_method: spree_payment_methods(:credit_card),
      source: spree_credit_cards(:ready_to_ship),
      response_code: 'BGS-1',
      order: nil,
      cart: nil,
      order_group: group,
      amount: 100,
      status: 'completed'
    )
  end

  let!(:seller_split) do
    Spree::PaymentSplit.create!(
      currency: 'USD',
      refunded_amount: 0,
      payment: payment,
      order: seller_order,
      authorized_amount: 40,
      captured_amount: 40
    )
  end
  let!(:first_party_split) do
    Spree::PaymentSplit.create!(
      currency: 'USD',
      refunded_amount: 0,
      payment: payment,
      order: first_party_order,
      authorized_amount: 60,
      captured_amount: 60
    )
  end

  before { payment }

  # The default. An operator cancelling an order is not thereby asking to move
  # money — that is a separate decision, and the plain path already treats it
  # as one.
  context 'without refund_payments' do
    it 'refunds nothing' do
      expect { described_class.call(order: seller_order) }.not_to change { Spree::Refund.count }
    end

    it 'still releases what the order had reserved but never drew' do
      seller_split.update!(captured_amount: 10)

      described_class.call(order: seller_order)

      expect(seller_split.reload.authorized_amount).to eq(10)
    end
  end

  # A parcel reserves what it is about to draw before asking the gateway, so a
  # share can hold a claim while the charge is still in flight. Settling
  # through that would release an authorization about to be drawn, or refund
  # money nobody took — and it must hold even when a sibling's capture has
  # already completed the shared payment.
  context 'while a capture is still in flight' do
    let(:in_flight_payment) do
      Spree::Payment.create!(
        payment_method: spree_payment_methods(:credit_card),
        source: spree_credit_cards(:ready_to_ship),
        response_code: 'BGS-2',
        order: nil,
        cart: nil,
        order_group: group,
        amount: 40,
        status: 'completed'
      )
    end
    let!(:claimed_split) do
      Spree::PaymentSplit.create!(
        currency: 'USD',
        captured_amount: 0,
        refunded_amount: 0,
        payment: in_flight_payment,
        order: seller_order,
        authorized_amount: 40,
        claimed_amount: 40
      )
    end

    before { seller_split.destroy! }

    it 'leaves the claimed share alone rather than releasing it' do
      described_class.call(order: seller_order)

      expect(claimed_split.reload.authorized_amount).to eq(40)
    end

    # The payment reads completed because a *sibling's* capture finished it —
    # which says nothing about whether this share's charge landed.
    it 'holds even when a sibling’s capture completed the shared payment' do
      in_flight_payment.capture_events.create!(amount: 40)

      expect {
        described_class.call(order: seller_order, refund_payments: true)
      }.not_to change { claimed_split.reload.authorized_amount }
    end

    it 'refunds nothing the gateway has not confirmed' do
      expect {
        described_class.call(order: seller_order, refund_payments: true)
      }.not_to change { Spree::Refund.count }
    end
  end

  # Store credit, and the gift card it is made from, goes back however the
  # order is cancelled — as on the ungrouped path.
  context 'when the shared payment is a gift card' do
    let(:gift_card) { Spree::GiftCard.create!(store: store, amount: 100, amount_used: 100, status: 'redeemed', redeemed_at: Time.current) }
    let(:store_credit) do
      Spree::StoreCredit.create!(
        currency: 'USD',
        created_by: spree_admin_users(:admin),
        store: store,
        customer: nil,
        amount: 100,
        amount_used: 100,
        originator: gift_card
      )
    end
    let(:payment) { store_credit_payment(status: 'completed') }

    def store_credit_payment(status:)
      # A split checkout carries the card on its cart, not on the group.
      allow_any_instance_of(Spree::PaymentMethod::StoreCredit).to receive(:available_for_order?).and_return(true)
      Spree::Payment.create!(
        order_group: group,
        payment_method: Spree::PaymentMethod::StoreCredit.create!(name: 'Store Credit', auto_capture: true, store: store),
        source: store_credit,
        amount: 100,
        status: status,
        response_code: '1-SC-20141111111111'
      )
    end

    before do
      Spree::StoreCreditEvent.create!(
        store_credit: store_credit,
        action: Spree::StoreCredit::CAPTURE_ACTION,
        amount: 100,
        authorization_code: payment.response_code
      )
    end

    context 'when the shares were only authorized' do
      let(:store_credit) do
        Spree::StoreCredit.create!(
          currency: 'USD',
          created_by: spree_admin_users(:admin),
          store: store,
          customer: nil,
          amount: 100,
          amount_authorized: 100,
          originator: gift_card
        )
      end
      let(:payment) { store_credit_payment(status: 'pending') }
      let!(:seller_split) do
        Spree::PaymentSplit.create!(
          currency: 'USD',
          refunded_amount: 0,
          payment: payment,
          order: seller_order,
          authorized_amount: 40,
          captured_amount: 0
        )
      end
      let!(:first_party_split) do
        Spree::PaymentSplit.create!(
          currency: 'USD',
          refunded_amount: 0,
          payment: payment,
          order: first_party_order,
          authorized_amount: 60,
          captured_amount: 0
        )
      end

      before do
        Spree::StoreCreditEvent.where(store_credit: store_credit).delete_all
        Spree::StoreCreditEvent.create!(
          action: Spree::StoreCredit::AUTHORIZE_ACTION,
          store_credit: store_credit,
          amount: 100,
          authorization_code: payment.response_code
        )
      end

      it 'releases only this order’s part of the hold, back to the card' do
        described_class.call(order: seller_order)

        expect(store_credit.reload.amount_authorized).to eq(60)
        expect(gift_card.reload.amount_used).to eq(60)
        expect(payment.reload).to be_pending
      end
    end

    it 'returns this order’s share to the card without refund_payments' do
      described_class.call(order: seller_order)

      expect(gift_card.reload.amount_used).to eq(60)
      expect(gift_card.status).to eq('partially_redeemed')
      expect(first_party_split.reload.captured_amount).to eq(60)
    end
  end

  context 'with refund_payments' do
    it 'gives back what this order was actually paid' do
      described_class.call(order: seller_order, refund_payments: true)

      expect(Spree::Refund.where(order_id: seller_order.id).sum(:amount)).to eq(40)
    end

    it 'leaves the sibling’s money alone' do
      described_class.call(order: seller_order, refund_payments: true)

      expect(Spree::Refund.where(order_id: first_party_order.id)).to be_empty
      expect(first_party_split.reload.captured_amount).to eq(60)
    end

    # A refund still waiting on the provider already holds part of the share.
    it 'gives back only what a refund waiting on the provider has not claimed' do
      Spree::Refund.create!(
        transaction_id: 'refund-1',
        reason: Spree::RefundReason.create!(name: 'Goodwill 1'),
        status: 'requested',
        payment: payment,
        order: seller_order,
        amount: 10
      )

      described_class.call(order: seller_order, refund_payments: true)

      expect(Spree::Refund.where(order_id: seller_order.id).not_failed.sum(:amount)).to eq(40)
    end

    it 'honours an explicit smaller amount' do
      described_class.call(order: seller_order, refund_payments: true, refund_amount: 15)

      expect(Spree::Refund.where(order_id: seller_order.id).sum(:amount)).to eq(15)
    end
  end
end
