require 'spec_helper'

RSpec.describe 'SpreeAdyen payment sources paid later' do
  let(:store) { Spree::Store.default }
  let(:gateway) { create(:adyen_gateway, store: store) }
  let(:order) { create(:completed_order_with_totals, store: store) }
  let(:digital_link) { create(:digital_link, line_item: order.line_items.first) }

  before do
    order.payments.delete_all
    order.update_columns(payment_status: 'authorized')
  end

  %w[BankTransfer Boleto].each do |name|
    it "holds back a download until the #{name.underscore.humanize(capitalize: false)} is paid" do
      source = "SpreeAdyen::PaymentSources::#{name}".constantize.create!(payment_method: gateway)
      payment = create(:payment, order: order, payment_method: gateway, source: source, amount: order.total, status: 'pending')
      expect(digital_link.reload.authorizable?).to be false

      payment.update_columns(status: 'completed')
      order.update_columns(payment_status: 'paid')
      expect(digital_link.reload.authorizable?).to be true
    end
  end
end
