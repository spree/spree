require 'spec_helper'

describe Spree::StoreCredits::Remove, type: :service do
  use_record_fixtures

  describe '#call' do
    subject { described_class.call(order: order) }

    let(:store) { @default_store }
    let(:order_total) { 500.00 }
    let(:order) do
      spree_orders(:empty).tap do |order|
        order.update!(customer: store_credit.customer)
        order.update_column(:total, order_total)
      end
    end

    context 'when order is not complete' do
      let(:store_credit) do
        create_store_credit(customer: spree_customers(:jane), amount: order_total - 1, store: store)
      end

      before do
        Spree::PaymentMethod::StoreCredit.create!(name: 'Store Credit 1', auto_capture: true)
        Spree::StoreCredits::Apply.call(order: order)
      end

      it { expect { subject }.to change { order.payments.checkout.store_credits.count }.from(1).to(0) }
      it { expect { subject }.to change { order.payments.with_state(:invalid).store_credits.count }.from(0).to(1) }
    end

    context 'when a gift card is applied to the order' do
      let(:order) { spree_orders(:unpacked).tap { |order| order.line_items.sole.update!(price: 30) } }
      let(:gift_card) { Spree::GiftCard.create!(amount: 50, store: store) }
      let(:gift_card_payments) { order.payments.store_credits.where(source: gift_card.store_credits) }

      before do
        Spree::Config[:geocode_addresses] = false
        order.update_column(:total, 30)
        Spree::GiftCards::Apply.call(gift_card: gift_card, order: order)
      end

      after do
        Spree::Config[:geocode_addresses] = true
      end

      it 'leaves the gift card payment alone' do
        expect(subject).to be_success
        expect(gift_card_payments.valid.count).to eq(1)
        expect(gift_card.reload.amount_remaining).to eq(20)
      end

      it 'still returns the full balance when the gift card is removed afterwards' do
        subject
        Spree::GiftCards::Remove.call(order: order.reload)

        expect(gift_card.reload.amount_remaining).to eq(50)
      end
    end

    context 'when order is complete' do
      let(:order) do
        spree_orders(:placed).tap do |order|
          create_payment(
            order: order,
            amount: order.total,
            payment_method: Spree::PaymentMethod::StoreCredit.create!(name: 'Store Credit 1', auto_capture: true),
            source: create_store_credit(customer: order.customer, amount: order.total, store: store)
          )
        end
      end
      let(:store_credit_payments) { order.payments.checkout.store_credits }

      before do
        subject
        order.reload
      end

      it { expect(order.payments.checkout.store_credits).to eq store_credit_payments }
    end
  end
end
