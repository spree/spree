require 'spec_helper'

RSpec.describe Spree::CommissionLine, type: :model do
  use_record_fixtures

  let(:store) { @default_store }
  let(:order) { spree_orders(:empty) }
  let(:seller) { spree_sellers(:northwind) }
  let(:line_item) { Spree::LineItem.create!(quantity: 1, price: 10, order: order, variant: spree_variants(:shirt)) }
  let(:fulfillment) { Spree::Fulfillment.create!(order: order, stock_location: spree_stock_locations(:warehouse)) }

  def new_line(**attributes)
    described_class.new(
      order: order, seller: seller, kind: 'percentage', rate: 10, amount: 10, tax_amount: 0, total: 10, currency: 'USD', **attributes
    )
  end

  describe 'what it is charged against' do
    it 'accepts an item' do
      expect(new_line(line_item: line_item)).to be_valid
    end

    it 'accepts a delivery' do
      expect(new_line(fulfillment: fulfillment)).to be_valid
    end

    it 'refuses both at once' do
      expect(new_line(line_item: line_item, fulfillment: fulfillment)).not_to be_valid
    end

    it 'refuses neither' do
      expect(new_line).not_to be_valid
    end
  end

  # A settlement record has to survive the configuration that produced it,
  # because a marketplace still has to explain a charge it already made.
  it 'outlives the rate it was calculated from' do
    rate = Spree::CommissionRate.create!(name: 'Commission rate 1', kind: 'percentage', value: 10, store: store)
    line = new_line(line_item: line_item, commission_rate: rate).tap(&:save!)

    rate.destroy

    expect(line.reload).to be_persisted
    expect(line.commission_rate).to be_nil
    expect(line.rate).to eq(10)
  end

  it 'renders its parts as money' do
    line = described_class.new(amount: 10, tax_amount: 2.1, total: 12.1, currency: 'USD')

    expect(line.display_amount.to_s).to eq('$10.00')
    expect(line.display_tax_amount.to_s).to eq('$2.10')
    expect(line.display_total.to_s).to eq('$12.10')
  end
end
