require 'spec_helper'

RSpec.describe Spree::SampleData::SellerOrders do
  let(:store) { @default_store }
  let(:seller) { Spree.seller_create_workflow.call(store: store, attributes: { name: 'Sample seller', status: 'approved' }).value }

  before { store.commission_rates.where(enabled: true).update_all(enabled: false) }

  it 'gives the seller orders whose fee, earning and refund agree' do
    orders = Spree::Events.disable { described_class.call(seller: seller).value }

    expect(orders).to all(have_attributes(seller: seller, payment_status: a_string_matching(/paid|refunded/)))
    expect(orders.map(&:fulfillment_status)).to eq((['fulfilled'] * 8) + (['unfulfilled'] * 2))
    orders.each { |order| expect(order.commission_total).to eq(order.total * BigDecimal('0.15')) }

    earnings = seller.seller_transfers.earnings.includes(:order)
    expect(earnings.size).to eq(8)
    earnings.each { |earning| expect(earning.amount).to eq(earning.order.total - earning.order.commission_total) }

    refund = Spree::Refund.find_by!(order: orders)
    expect(seller.seller_transfers.reversals_only.sum(:amount)).to eq(-refund.amount * BigDecimal('0.85'))

    expect(seller.seller_payouts.order(:id).map(&:status)).to eq(%w[completed pending])
    expect(Spree::Return.where(order: orders).pluck(:status)).to contain_exactly('refunded', 'requested')
    expect(Spree::Claim.where(order: orders).pluck(:status)).to eq(['open'])
  end
end
