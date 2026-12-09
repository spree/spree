require 'spec_helper'

RSpec.describe SpreeStripe::PaymentSources::BankTransfer, type: :model do
  let(:store) { Spree::Store.default }
  let(:gateway) { create(:stripe_gateway, store: store) }
  let(:order) { create(:completed_order_with_totals, store: store) }
  let(:digital_link) { create(:digital_link, line_item: order.line_items.first) }
  let(:transfer) { described_class.create!(payment_method: gateway) }

  before do
    order.payments.delete_all
    order.update_columns(payment_status: 'authorized')
  end

  it 'holds back a download until the transfer arrives' do
    payment = create(:payment, order: order, payment_method: gateway, source: transfer, amount: order.total, status: 'pending')
    expect(digital_link.reload.authorizable?).to be false

    payment.update_columns(status: 'completed')
    order.update_columns(payment_status: 'paid')
    expect(digital_link.reload.authorizable?).to be true
  end
end
