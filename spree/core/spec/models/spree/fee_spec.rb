require 'spec_helper'

describe Spree::Fee, type: :model do
  use_record_fixtures

  let(:order) { spree_orders(:draft) }

  it 'is valid order-level (no adjustable)' do
    fee = described_class.new(order: order, amount: 5, label: 'COD', kind: 'payment')
    expect(fee).to be_valid
    expect(fee).to be_order_level
  end

  it 'may target a line item' do
    fee = described_class.new(order: order, line_item: order.line_items.first, amount: 3, label: 'Gift wrap', kind: 'gift_wrap')
    expect(fee).to be_valid
    expect(fee).not_to be_order_level
  end

  it 'accepts a kind an extension appended to the list' do
    stub_const("#{described_class}::KINDS", described_class::KINDS + ['insurance'])
    fee = described_class.new(order: order, amount: 5, label: 'Insurance', kind: 'insurance')
    expect(fee).to be_valid
  end
end
