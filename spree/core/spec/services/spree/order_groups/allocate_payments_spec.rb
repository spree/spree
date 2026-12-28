require 'spec_helper'

RSpec.describe Spree::OrderGroups::AllocatePayments do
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

  def child_order(total, **attributes)
    Spree::Order.create!(store: store, order_group: group, customer: group.customer, total: total, **attributes)
  end

  def payment_for(amount, status: 'completed')
    create_payment(
      response_code: "BGS-#{SecureRandom.hex(3)}",
      order: nil,
      cart: nil,
      order_group: group,
      amount: amount,
      status: status
    )
  end

  def shares_by_order
    group.orders.order(:id).map { |order| order.payment_splits.sum(:authorized_amount) }
  end

  # Totals that do not divide evenly, paid by two payments that likewise do
  # not. Each payment rounding on its own would hand one child a penny too
  # many and another a penny too few, so one reads overcharged and another
  # underpaid even though the group took exactly what it was owed.
  describe 'several payments against totals that do not divide evenly' do
    let!(:orders) do
      [BigDecimal('33.33'), BigDecimal('33.33'), BigDecimal('33.34')].map do |total|
        child_order(total, seller: seller)
      end
    end

    before do
      payment_for(50)
      payment_for(50)
      described_class.call(group: group)
    end

    it 'gives each child exactly its own total' do
      expect(shares_by_order).to eq([BigDecimal('33.33'), BigDecimal('33.33'), BigDecimal('33.34')])
    end

    it 'shares out every penny the customer paid' do
      expect(Spree::PaymentSplit.sum(:authorized_amount)).to eq(100)
    end
  end

  # A card declined before the retry that paid is kept as a failed payment.
  # It took nothing, so it must not use up the children's balances.
  describe 'a declined attempt before the payment that went through' do
    let!(:orders) do
      [BigDecimal('90'), BigDecimal('10')].map do |total|
        child_order(total, seller: seller)
      end
    end

    before do
      payment_for(100, status: 'failed')
      payment_for(100)
      described_class.call(group: group)
    end

    it 'shares out only the payment that took the money' do
      expect(shares_by_order).to eq([BigDecimal('90'), BigDecimal('10')])
      expect(Spree::PaymentSplit.joins(:payment).where(Spree::Payment.table_name => { status: 'failed' })).to be_empty
    end
  end

  describe 'a yen checkout' do
    let!(:orders) do
      [BigDecimal('333'), BigDecimal('333'), BigDecimal('334')].map do |total|
        child_order(total, seller: seller).tap do |order|
          order.update_columns(currency: 'JPY')
        end
      end
    end

    before do
      group.update_columns(currency: 'JPY')
      payment_for(500)
      payment_for(500)
      described_class.call(group: group.reload)
    end

    it 'shares out whole yen, each child getting exactly its total' do
      expect(shares_by_order).to eq([BigDecimal('333'), BigDecimal('333'), BigDecimal('334')])
      expect(Spree::PaymentSplit.sum(:authorized_amount)).to eq(BigDecimal('1000'))
    end
  end

  describe 'one payment' do
    let!(:orders) do
      [BigDecimal('40'), BigDecimal('60')].map do |total|
        child_order(total)
      end
    end

    before do
      payment_for(100)
      described_class.call(group: group)
    end

    it 'splits it by what each child is worth' do
      expect(shares_by_order).to eq([BigDecimal('40'), BigDecimal('60')])
    end

    it 'records a completed payment as captured' do
      expect(Spree::PaymentSplit.sum(:captured_amount)).to eq(100)
    end
  end

  # A child that is owed nothing must not weigh its sibling's share up past
  # what the payment holds.
  describe 'a child whose total is below zero' do
    let!(:orders) { [child_order(BigDecimal('-98')), child_order(BigDecimal('100'))] }

    before do
      payment_for(2)
      described_class.call(group: group)
    end

    it 'shares out no more than was paid' do
      expect(shares_by_order).to eq([BigDecimal('0'), BigDecimal('2')])
    end
  end

  # A second charge for the same basket, recorded to be returned.
  describe 'a payment Spree is returning' do
    let!(:orders) do
      [BigDecimal('40'), BigDecimal('60')].map do |total|
        child_order(total)
      end
    end
    let!(:returned) { payment_for(100).tap(&:mark_unapplied!) }

    before do
      payment_for(100)
      described_class.call(group: group)
    end

    it 'gives it no share, so the payment kept covers each child' do
      expect(returned.payment_splits).to be_empty
      expect(shares_by_order).to eq([BigDecimal('40'), BigDecimal('60')])
    end
  end

  describe 'a pending payment' do
    let!(:order) { child_order(25) }

    before do
      payment_for(25, status: 'pending')
      described_class.call(group: group)
    end

    it 'authorises the share without capturing it' do
      split = order.payment_splits.sole

      expect(split.authorized_amount).to eq(25)
      expect(split.captured_amount).to eq(0)
    end
  end

  describe 'replaying' do
    let!(:order) { child_order(25) }

    it 'writes each share once' do
      payment_for(25)
      described_class.call(group: group)

      expect { described_class.call(group: group.reload) }.not_to change { Spree::PaymentSplit.count }
    end
  end
end
