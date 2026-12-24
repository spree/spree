require 'spec_helper'

RSpec.shared_examples 'a purchase totals host' do
  describe '#quantity' do
    it 'sums line item quantities' do
      record = new_record_with_line_items
      record.line_items.first.update_column(:quantity, 3)

      expect(record.quantity).to eq(3)
    end
  end

  describe '#amount' do
    it 'sums line item amounts' do
      record = new_record_with_line_items(line_items_count: 2, line_items_price: 2.5)

      expect(record.amount).to eq(5)
    end

    it 'stays a zero BigDecimal with no line items' do
      amount = new_record.amount

      expect(amount).to eq(0)
      expect(amount).to be_a(BigDecimal)
    end
  end

  describe '#outstanding_balance?' do
    it 'reflects a non-zero balance' do
      expect(new_record(total: 10.10, payment_total: 9.50).outstanding_balance?).to be(true)
      expect(new_record(total: 8.25, payment_total: 10.44).outstanding_balance?).to be(true)
      expect(new_record(total: 10.10, payment_total: 10.10).outstanding_balance?).to be(false)
    end
  end

  describe '#paid?' do
    it 'requires a positive total fully covered by payments' do
      expect(new_record(total: 100, payment_total: 100)).to be_paid
      expect(new_record(total: 100, payment_total: 40)).not_to be_paid
      expect(new_record(total: 0, payment_total: 0)).not_to be_paid
    end
  end

  describe '#fulfillment_discount' do
    it 'sums fulfillment-attached discounts as a positive amount' do
      record = new_record_with_line_items
      fulfillment = create_fulfillment(record)
      create_fulfillment_discount(record, fulfillment)

      expect(record.fulfillment_discount).to eq(4)
    end
  end
end

RSpec.describe Spree::Purchase::Totals do
  use_record_fixtures

  let(:store) { @default_store }

  def add_line_items(record, line_items_count: 1, line_items_price: 10)
    spree_variants(:shirt, :cap).first(line_items_count).each do |variant|
      record.line_items.create!(variant: variant, quantity: 1, price: line_items_price)
    end
    record
  end

  context 'included in Spree::Cart' do
    def new_record(**attributes)
      Spree::Cart.new(store: @default_store, currency: 'USD', **attributes)
    end

    def new_record_with_line_items(**attributes)
      add_line_items(spree_carts(:empty), **attributes)
    end

    def create_fulfillment(record)
      Spree::Fulfillment.create!(cart: record, stock_location: spree_stock_locations(:warehouse), cost: 100)
    end

    def create_fulfillment_discount(record, fulfillment)
      Spree::Discount.create!(
        label: 'Discount',
        order: nil,
        cart: record,
        line_item: nil,
        fulfillment: fulfillment,
        amount: -4,
        kind: 'promotion'
      )
    end

    it_behaves_like 'a purchase totals host'
  end

  describe '#refresh_payment_total!' do
    let(:order) { spree_orders(:placed) }
    let(:payment) do
      Spree::Payment.create!(
        payment_method: spree_payment_methods(:credit_card),
        source: spree_credit_cards(:ready_to_ship),
        response_code: 'BGS-1',
        order: order,
        amount: order.total,
        status: 'completed'
      )
    end

    it 'nets out completed and empty refunds only' do
      Spree::Refund.create!(
        transaction_id: 'refund-1',
        reason: Spree::RefundReason.create!(name: 'Goodwill 1'),
        status: 'completed',
        payment: payment,
        amount: 5
      )
      Spree::Refund.create!(
        transaction_id: 'refund-2',
        reason: Spree::RefundReason.create!(name: 'Goodwill 2'),
        status: 'completed',
        payment: payment,
        amount: 3
      ).update_column(:status, nil)
      Spree::Refund.create!(
        transaction_id: 'refund-3',
        reason: Spree::RefundReason.create!(name: 'Goodwill 3'),
        status: 'requested',
        payment: payment,
        amount: 2
      )
      Spree::Refund.create!(
        transaction_id: 'refund-4',
        reason: Spree::RefundReason.create!(name: 'Goodwill 4'),
        status: 'failed',
        failure_reason: 'Refused by the provider',
        payment: payment,
        amount: 1
      )

      order.refresh_payment_total!

      expect(order.reload.payment_total).to eq(payment.amount - 8)
    end
  end

  context 'included in Spree::Order' do
    def new_record(**attributes)
      Spree::Order.new(store: @default_store, currency: 'USD', **attributes)
    end

    def new_record_with_line_items(**attributes)
      add_line_items(spree_orders(:empty), **attributes)
    end

    def create_fulfillment(record)
      Spree::Fulfillment.create!(order: record, stock_location: spree_stock_locations(:warehouse), cost: 100)
    end

    def create_fulfillment_discount(record, fulfillment)
      Spree::Discount.create!(
        label: 'Discount',
        order: record,
        cart: nil,
        line_item: nil,
        fulfillment: fulfillment,
        amount: -4,
        kind: 'promotion'
      )
    end

    it_behaves_like 'a purchase totals host'
  end
end
