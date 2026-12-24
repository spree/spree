require 'spec_helper'

# A payment shared by a split checkout holds several orders' money, so what one
# of them may take back is bounded by its own share — not by the payment's
# balance, which says nothing about whose money is left in it.
RSpec.describe Spree::Refunds::Create, 'against a shared payment' do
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

  let!(:seller_order) { spree_orders(:empty).tap { |order| order.update!(order_group: group, seller: seller, total: 40) } }
  let!(:first_party_order) { spree_orders(:other_empty).tap { |order| order.update!(order_group: group, total: 60) } }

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

  it 'leaves the refund requested when the provider answers later' do
    payment.payment_method.update!(preferred_requested_mode: true)

    result = described_class.call(payment: payment, amount: 40, order: seller_order)

    expect(result).to be_success
    expect(result.value.reload).to be_requested
    expect(result.value.order).to eq(seller_order)
  end

  it 'refunds up to the order’s own share' do
    result = described_class.call(payment: payment, amount: 40, order: seller_order)

    expect(result).to be_success
    expect(result.value.amount).to eq(40)
  end

  it 'refuses to spend a sibling’s money, even though the payment holds it' do
    result = described_class.call(payment: payment, amount: 70, order: seller_order)

    expect(result).to be_failure
    expect(payment.reload.refunds).to be_empty
  end

  it 'refuses once the order’s share is already refunded' do
    described_class.call(payment: payment, amount: 40, order: seller_order)
    seller_split.reload

    result = described_class.call(payment: payment, amount: 5, order: seller_order)

    expect(result).to be_failure
  end

  # Nothing can fill this in afterwards: a shared payment cannot say which of
  # its orders is being put right, so a refund without one would credit the
  # gateway while no child's totals or share moved.
  it 'refuses a refund that names no order' do
    result = described_class.call(payment: payment, amount: 10)

    expect(result).to be_failure
    expect(payment.reload.refunds).to be_empty
  end

  it 'stamps the refund with the order it put right' do
    refund = described_class.call(payment: payment, amount: 10, order: seller_order).value

    expect(refund.order).to eq(seller_order)
  end
end
