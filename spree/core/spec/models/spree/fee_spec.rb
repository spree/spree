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

  it 'rejects negative amounts — credits are manual discounts' do
    fee = described_class.new(order: order, amount: -5, label: 'Credit', kind: 'surcharge')
    expect(fee).not_to be_valid
    expect(fee.errors[:amount]).to be_present
  end

  it 'requires kind and label' do
    fee = described_class.new(order: order, amount: 5)
    expect(fee).not_to be_valid
    expect(fee.errors[:kind]).to be_present
    expect(fee.errors[:label]).to be_present
  end

  it 'rejects a kind outside the known list' do
    fee = described_class.new(order: order, amount: 5, label: 'Mystery', kind: 'nonsense')
    expect(fee).not_to be_valid
    expect(fee.errors[:kind]).to be_present
  end

  it 'accepts a kind an extension appended to the list' do
    stub_const("#{described_class}::KINDS", described_class::KINDS + ['insurance'])
    fee = described_class.new(order: order, amount: 5, label: 'Insurance', kind: 'insurance')
    expect(fee).to be_valid
  end

  it 'accepts a customs duty attached to a line item, snapshotting its classification' do
    line_item = order.line_items.first
    fee = described_class.new(
      order: order, line_item: line_item, amount: 12.5, label: 'Import duty', kind: 'duty',
      metadata: { 'hs_code' => '640411', 'country_of_origin' => 'VN', 'rate' => '0.125' }
    )

    expect(fee).to be_valid
    expect(fee.adjustable).to eq(line_item)
    expect(fee.metadata['hs_code']).to eq('640411')
  end

  it 'destroys its tax lines with it' do
    fee = Spree::Fee.create!(amount: 5, label: 'Handling fee', kind: 'handling', order: order)
    Spree::TaxLine.create!(
      amount: 1,
      rate: 0.05,
      label: 'Tax 5%',
      provider_id: 'internal',
      order: order,
      fee: fee,
      line_item: nil
    )
    expect { fee.destroy! }.to change(Spree::TaxLine, :count).by(-1)
  end
end
