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
