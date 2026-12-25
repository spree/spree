require 'spec_helper'

RSpec.describe Spree::SellerTransferReversalSubscriber do
  use_record_fixtures

  let(:store) { @default_store }
  let(:seller) { spree_sellers(:northwind) }
  let(:order) { spree_orders(:empty).tap { |order| order.update!(seller: seller, total: 100) } }
  let(:payment) { create_payment(response_code: 'BGS-1', order: order, amount: 100, status: 'completed') }
  let(:workflow) { double(call: nil) }

  before { allow(Spree).to receive(:seller_transfer_reverse_workflow).and_return(workflow) }

  def deliver(name, record, metadata = {})
    described_class.new.call(
      Spree::Event.new(name: name, payload: { 'id' => record.prefixed_id }, metadata: metadata, store_id: store.id)
    )
  end

  it "reverses the seller's earning for a refund created completed" do
    refund = create_refund(transaction_id: 'refund-1', payment: payment, amount: 10)

    deliver('refund.created', refund)

    expect(workflow).to have_received(:call).with(order: order, amount: refund.amount, refund: refund)
  end

  # A second charge on a paid order, returned: the seller's earning stands.
  it 'leaves the earning alone when Spree returned a payment it never kept' do
    payment.mark_unapplied!
    refund = create_refund(
      transaction_id: 'refund-2',
      reason: Spree::RefundReason.create!(name: 'Goodwill 2'),
      payment: payment,
      amount: 100
    )

    deliver('refund.created', refund)
    deliver('payment.refunded', payment, refund_id: refund.prefixed_id)

    expect(workflow).not_to have_received(:call)
  end

  it 'waits for a refund the provider has not answered yet' do
    refund = create_refund(
      transaction_id: 'refund-3',
      reason: Spree::RefundReason.create!(name: 'Goodwill 3'),
      status: 'requested',
      payment: payment,
      amount: 10
    )

    deliver('refund.created', refund)

    expect(workflow).not_to have_received(:call)
  end

  it 'reverses the refund the payment.refunded event names, once it completed' do
    completed = create_refund(
      transaction_id: 'refund-4',
      reason: Spree::RefundReason.create!(name: 'Goodwill 4'),
      payment: payment,
      amount: 10
    )

    deliver('payment.refunded', payment, refund_id: completed.prefixed_id)

    expect(workflow).to have_received(:call).once.with(order: order, amount: completed.amount, refund: completed)
  end

  # A refund made before the order shipped reversed nothing then, and must not
  # be reversed later because another refund completed.
  it "leaves the payment's other refunds alone" do
    create_refund(
      transaction_id: 'refund-5',
      reason: Spree::RefundReason.create!(name: 'Goodwill 5'),
      payment: payment,
      amount: 5
    )
    latest = create_refund(
      transaction_id: 'refund-6',
      reason: Spree::RefundReason.create!(name: 'Goodwill 6'),
      payment: payment,
      amount: 10
    )

    deliver('payment.refunded', payment, refund_id: latest.prefixed_id)

    expect(workflow).to have_received(:call).once.with(order: order, amount: latest.amount, refund: latest)
  end

  # A return, claim or exchange that pays back as store credit writes no
  # refund, so the credit is what the seller's clawback hangs off.
  describe 'store credit issued against the order' do
    it "reverses the seller's earning for it" do
      credit = create_store_credit(store: store, customer: order.customer, refunded_order: order, amount: 40)

      deliver('store_credit.created', credit)

      expect(workflow).to have_received(:call).with(order: order, amount: credit.amount, store_credit: credit)
    end

    it 'leaves credit that settles no order alone' do
      deliver('store_credit.created', create_store_credit(store: store, customer: spree_customers(:jane), amount: 40))

      expect(workflow).not_to have_received(:call)
    end

    it "leaves credit on the operator's own order alone" do
      first_party = spree_orders(:other_empty)
      credit = create_store_credit(store: store, customer: first_party.customer, refunded_order: first_party, amount: 40)

      deliver('store_credit.created', credit)

      expect(workflow).not_to have_received(:call)
    end
  end
end
