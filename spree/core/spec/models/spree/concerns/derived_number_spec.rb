require 'spec_helper'

RSpec.describe Spree::DerivedNumber do
  use_record_fixtures

  let(:order) { spree_orders(:empty) }
  let(:paid_order) { spree_orders(:other_empty).tap { |order| order.update!(total: 45.75) } }

  def create_fulfillment
    Spree::Fulfillment.create!(order: order, stock_location: spree_stock_locations(:warehouse))
  end

  describe 'fulfillments' do
    it 'derives the number from the order and position' do
      first = create_fulfillment
      second = create_fulfillment

      expect([first.number, second.number]).to eq(["#{order.number}-F1", "#{order.number}-F2"])
    end

    it 'does not write the column' do
      fulfillment = create_fulfillment

      expect(fulfillment.reload[:number]).to be_nil
    end

    it 'keeps a stored number on legacy rows' do
      fulfillment = create_fulfillment
      fulfillment.update_column(:number, 'F00012345678')

      expect(fulfillment.reload.number).to eq('F00012345678')
    end

    it 'keeps positions stable when an earlier sibling is canceled' do
      first = create_fulfillment
      second = create_fulfillment
      first.update!(status: 'canceled')

      expect(second.number).to eq("#{order.number}-F2")
    end
  end

  describe 'payments' do
    it 'derives the number from the order and position' do
      payment = Spree::Payment.create!(
        payment_method: spree_payment_methods(:credit_card),
        source: spree_credit_cards(:ready_to_ship),
        amount: 45.75,
        response_code: 'BGS-1',
        order: paid_order
      )

      expect(payment.number).to eq("#{paid_order.number}-P1")
    end

    it 'numbers a second payment on the same order' do
      Spree::Payment.create!(
        payment_method: spree_payment_methods(:credit_card),
        source: spree_credit_cards(:ready_to_ship),
        amount: 45.75,
        response_code: 'BGS-2',
        order: paid_order
      )
      second = Spree::Payment.create!(
        payment_method: spree_payment_methods(:credit_card),
        source: spree_credit_cards(:ready_to_ship),
        response_code: 'BGS-3',
        order: paid_order,
        amount: 0
      )

      expect(second.number).to eq("#{paid_order.number}-P2")
    end

    it 'derives from the cart while checkout is still in progress' do
      cart = spree_carts(:empty)
      payment = Spree::Payment.create!(
        payment_method: spree_payment_methods(:credit_card),
        source: spree_credit_cards(:ready_to_ship),
        response_code: 'BGS-4',
        cart: cart,
        order: nil,
        amount: 0
      )

      expect(payment.number).to eq("#{cart.number}-P1")
    end
  end

  describe 'gateway options' do
    let(:payment) do
      Spree::Payment.create!(
        payment_method: spree_payment_methods(:credit_card),
        source: spree_credit_cards(:ready_to_ship),
        amount: 45.75,
        order: paid_order
      )
    end

    it 'sends the payment number as the gateway order reference' do
      expect(payment.gateway_options[:order_id]).to eq(payment.number)
    end

    it 'builds the idempotency key from the immutable prefixed id' do
      expect(payment.gateway_options[:idempotency_key]).to eq("spree-#{payment.prefixed_id}")
    end

    it 'keeps the idempotency key stable when an earlier sibling is destroyed' do
      first = Spree::Payment.create!(
        payment_method: spree_payment_methods(:credit_card),
        source: spree_credit_cards(:ready_to_ship),
        amount: 45.75,
        response_code: 'BGS-5',
        order: paid_order
      )
      second = Spree::Payment.create!(
        payment_method: spree_payment_methods(:credit_card),
        source: spree_credit_cards(:ready_to_ship),
        response_code: 'BGS-6',
        order: paid_order,
        amount: 0
      )
      key_before = second.gateway_options[:idempotency_key]

      first.destroy!

      # The display number shifts (accepted trade-off); the gateway key must not.
      expect(second.reload.gateway_options[:idempotency_key]).to eq(key_before)
    end
  end
end
