require 'spec_helper'

describe Spree::Discount, type: :model do
  use_record_fixtures

  let(:order) { spree_orders(:draft) }
  let(:line_item) { order.line_items.first }

  it 'is valid with an order owner and a line item adjustable' do
    discount = described_class.new(order: order, line_item: line_item, amount: -2, label: 'Promo', kind: 'manual')
    expect(discount).to be_valid
  end

  it 'requires exactly one owner' do
    discount = described_class.new(line_item: line_item, amount: -2, label: 'Promo', kind: 'manual')
    expect(discount).not_to be_valid
    expect(discount.errors[:base]).to include(I18n.t('spree.errors.messages.exactly_one_of_cart_or_order'))
  end

  it 'requires exactly one adjustable' do
    discount = described_class.new(order: order, amount: -2, label: 'Promo', kind: 'manual')
    expect(discount).not_to be_valid
    expect(discount.errors[:base]).to include(I18n.t('spree.errors.messages.exactly_one_adjustable'))

    discount.line_item = line_item
    discount.fulfillment = order.fulfillments.first
    expect(discount).not_to be_valid
  end

  it 'keeps provenance snapshots when the promotion is gone' do
    promotion = Spree::Promotion.create!(name: 'Promo', code: 'CODE-1', starts_at: 1.hour.ago)
    discount = Spree::Discount.create!(
      label: 'Discount',
      order: order,
      line_item: line_item,
      amount: -2,
      kind: 'promotion',
      promotion: promotion,
      code: 'SUMMER10',
      value: 10,
      value_type: 'percent'
    )

    promotion.destroy!

    expect(discount.reload.code).to eq('SUMMER10')
    expect(discount.promotion).to be_nil
  end

  describe '#owner' do
    it 'returns the order' do
      discount = Spree::Discount.new(amount: -5, label: 'Discount', kind: 'manual', order: order, line_item: line_item)
      expect(discount.owner).to eq(order)
    end
  end
end
