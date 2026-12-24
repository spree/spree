require 'spec_helper'

# Refunding one seller's order in a split checkout must leave its siblings
# alone: the customer's money comes back out of the one charge either way, but
# what each seller is owed does not move because a neighbour refunded.
RSpec.describe Spree::PaymentSplitSubscriber, :events, type: :model do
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

  let!(:seller_order) { Spree::Order.create!(store: store, order_group: group, customer: group.customer, seller: seller, total: 40) }
  let!(:first_party_order) { Spree::Order.create!(store: store, order_group: group, customer: group.customer, total: 60) }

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

  # A share moves only once the money has gone back, which payment.refunded
  # announces.
  def refund!(order, amount)
    Spree::Refund.create!(
      transaction_id: "refund-#{SecureRandom.hex(3)}",
      reason: Spree::RefundReason.create!(name: "Goodwill #{SecureRandom.hex(3)}"),
      status: 'completed',
      payment: payment,
      order: order,
      amount: amount
    ).tap do
      payment.publish_event('payment.refunded')
    end
  end

  def refund_as_store_credit!(order, amount)
    Spree::StoreCredit.create!(
      currency: 'USD',
      created_by: spree_admin_users(:admin),
      refunded_order: order,
      store: store,
      customer: order.customer,
      amount: amount
    )
  end

  it 'records the refund against only that order’s share' do
    refund!(seller_order, 15)

    expect(seller_split.reload.refunded_amount).to eq(15)
    expect(first_party_split.reload.refunded_amount).to eq(0)
  end

  it 'reports the refunded order as refunded and leaves the sibling’s share alone' do
    Spree::Orders::UpdateStatuses.call(order: first_party_order)

    refund!(seller_order, 40)

    expect(seller_order.reload.payment_status).to eq('refunded')
    expect(first_party_order.reload.payment_status).to eq('paid')
    expect(first_party_split.reload.refunded_amount).to eq(0)
  end

  it 'reports a part refund as partially refunded' do
    refund!(seller_order, 10)

    expect(seller_order.reload.payment_status).to eq('partially_refunded')
  end

  # A child order owns no payments, so its share is the only thing that can
  # say what it gave back — and credit never touches the share.
  it 'reports a credit refund against one child and leaves the sibling alone' do
    Spree::Orders::UpdateStatuses.call(order: first_party_order)

    refund_as_store_credit!(seller_order, 40)

    expect(seller_order.reload.payment_status).to eq('refunded')
    expect(first_party_order.reload.payment_status).to eq('paid')
  end

  it 'counts a credit refund alongside a gateway refund on the same child' do
    refund!(seller_order, 10)
    refund_as_store_credit!(seller_order, 30)

    expect(seller_order.reload.payment_status).to eq('refunded')
  end

  it 'leaves the share alone while the provider has not answered a refund' do
    Spree::Refund.create!(
      transaction_id: 'refund-2',
      reason: Spree::RefundReason.create!(name: 'Goodwill 2'),
      status: 'requested',
      payment: payment,
      order: seller_order,
      amount: 15
    )

    expect(seller_split.reload.refunded_amount).to eq(0)
  end

  it 'takes a refund back off the share when it fails after completing' do
    refund = refund!(seller_order, 15)
    refund.update!(status: 'failed', failure_reason: 'Refused')
    refund.publish_event('refund.failed')

    expect(seller_split.reload.refunded_amount).to eq(0)
  end

  it 'totals several refunds on one order rather than counting the last' do
    refund!(seller_order, 10)
    refund!(seller_order, 5)

    expect(seller_split.reload.refunded_amount).to eq(15)
  end

  # A share moved without re-summing would leave the order claiming money back
  # that the customer already has.
  it "takes the refund off that order's payment total and no sibling's" do
    refund!(seller_order, 15)

    expect(seller_order.reload.payment_total).to eq(25)
    expect(seller_order.amount_due).to eq(15)
    expect(first_party_order.reload.payment_total).to eq(60)
  end

  # An authorisation taken at checkout and settled once the sellers ship, so
  # the shares are on the books before any money is.
  context 'when the shared payment settles after placement' do
    let!(:pending_payment) do
      Spree::Payment.create!(
        payment_method: spree_payment_methods(:credit_card),
        source: spree_credit_cards(:ready_to_ship),
        response_code: 'BGS-2',
        order: nil,
        cart: nil,
        order_group: group,
        amount: 100,
        status: 'pending'
      )
    end

    before do
      Spree::PaymentSplit.create!(
        currency: 'USD',
        captured_amount: 0,
        refunded_amount: 0,
        payment: pending_payment,
        order: seller_order,
        authorized_amount: 40
      )
      Spree::PaymentSplit.create!(
        currency: 'USD',
        captured_amount: 0,
        refunded_amount: 0,
        payment: pending_payment,
        order: first_party_order,
        authorized_amount: 60
      )
      seller_split.destroy!
      first_party_split.destroy!
    end

    # order.paid is public webhook API, and it is published from the payment's
    # own after_commit — which runs before the subscriber marks the shares
    # captured, so the figure it reads has to count this payment's share itself.
    it 'declares each child paid' do
      published = []
      allow(Spree::Events).to receive(:publish).and_wrap_original do |original, name, *rest|
        published << name
        original.call(name, *rest)
      end

      pending_payment.complete!

      expect(published.count { |name| name == 'order.paid' }).to eq(2)
    end

    it "carries the settled money onto each child's payment total" do
      expect { pending_payment.complete! }.
        to change { seller_order.reload.payment_total }.from(0).to(40).
        and change { first_party_order.reload.payment_total }.from(0).to(60)
    end
  end

  # Tearing a payment down takes its shares with it, so the order it paid for
  # is left holding nothing.
  it "takes a destroyed share off the order's payment total" do
    expect { payment.destroy! }.
      to change { seller_order.reload.payment_total }.from(40).to(0)
  end

  it 'leaves an ungrouped order alone' do
    plain_order = Spree::Order.create!(store: store, customer: spree_customers(:sam), total: 20)
    plain_payment = Spree::Payment.create!(
      payment_method: spree_payment_methods(:credit_card),
      source: spree_credit_cards(:ready_to_ship),
      response_code: 'BGS-3',
      order: plain_order,
      amount: 20,
      status: 'completed'
    )

    expect {
      Spree::Refund.create!(
        transaction_id: 'refund-3',
        reason: Spree::RefundReason.create!(name: 'Goodwill 3'),
        status: 'completed',
        payment: plain_payment,
        amount: 5
      )
    }.not_to raise_error
  end
end
