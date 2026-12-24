require 'spec_helper'

# The order total can come down after the payment was authorized — a line
# removed, a discount added — so a parcel can be worth more than the order
# still owes. Dispatch then captures the balance rather than failing.
RSpec.describe Spree::Fulfillment, 'capture on dispatch after the order total came down' do
  use_record_fixtures

  let(:store) { @default_store }
  let(:order) { spree_orders(:empty_parcel).tap { |order| order.update!(total: 100) } }
  let(:payment_method) { Spree::PaymentMethod::Check.create!(name: 'Check 1', store: store, capture_method: 'on_dispatch') }
  let!(:payment) do
    Spree::Payment.create!(
      source: spree_credit_cards(:ready_to_ship),
      response_code: 'BGS-1',
      order: order,
      amount: 100,
      status: 'pending',
      payment_method: payment_method
    )
  end

  before { order.update_columns(total: 80) }

  it 'captures what the order still owes and releases the rest' do
    fulfillment = order.fulfillments.first
    allow(fulfillment).to receive(:final_price_with_items).and_return(BigDecimal('100'))

    fulfillment.send(:process_order_payments)

    expect(payment.reload).to be_completed
    expect(payment.captured_amount).to eq(80)
    expect(order.payments.pending).to be_empty
  end

  it 'reads the balance afresh when an earlier capture has not reached the loaded order' do
    Spree::Payment.create!(
      source: spree_credit_cards(:ready_to_ship),
      response_code: 'BGS-2',
      order: order,
      amount: 50,
      status: 'completed',
      payment_method: payment_method
    )
    fulfillment = order.fulfillments.first
    allow(fulfillment).to receive(:final_price_with_items).and_return(BigDecimal('50'))
    expect(fulfillment.order.payment_total).to eq(0)

    fulfillment.send(:process_order_payments)

    expect(payment.reload).to be_completed
    expect(payment.captured_amount).to eq(30)
  end
end
