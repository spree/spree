require 'spec_helper'

describe Spree::TaxLine, type: :model do
  use_record_fixtures

  let(:order) { spree_orders(:draft) }
  let(:line_item) { order.line_items.first }

  it 'is valid on a line item' do
    tax_line = described_class.new(order: order, line_item: line_item, amount: 1, rate: 0.1, label: 'VAT')
    expect(tax_line).to be_valid
  end

  it 'accepts a fee as adjustable' do
    fee = Spree::Fee.create!(amount: 5, label: 'Handling fee', kind: 'handling', order: order)
    tax_line = described_class.new(order: order, fee: fee, amount: 0.4, rate: 0.2, label: 'VAT')
    expect(tax_line).to be_valid
    expect(tax_line.adjustable).to eq(fee)
  end

  it 'requires exactly one adjustable' do
    tax_line = described_class.new(order: order, amount: 1, rate: 0.1, label: 'VAT')
    expect(tax_line).not_to be_valid

    tax_line.line_item = line_item
    tax_line.fulfillment = spree_fulfillments(:draft)
    expect(tax_line).not_to be_valid
  end

  describe 'post-sale rows' do
    let(:order) { spree_orders(:shipped) }
    let(:return_line) do
      shipped = spree_fulfillment_items(:shipped)
      Spree::Return.create!(
        order: order,
        stock_location: spree_stock_locations(:warehouse),
        return_line_items: [
          Spree::ReturnLineItem.new(
            fulfillment_item: shipped,
            line_item: shipped.line_item,
            variant: shipped.variant,
            quantity: 1
          )
        ]
      ).return_line_items.first
    end

    it 'can belong to a return line instead of a sale item' do
      tax_line = described_class.new(order: order, return_line_item: return_line, credit: true, amount: 1, rate: 0.1, label: 'VAT')

      expect(tax_line).to be_valid
      expect(tax_line.adjustable).to eq(return_line)
      expect(tax_line).to be_post_sale
    end

    it 'still takes exactly one adjustable' do
      tax_line = described_class.new(order: order, return_line_item: return_line, line_item: order.line_items.first,
                                     amount: 1, rate: 0.1, label: 'VAT')

      expect(tax_line).not_to be_valid
    end

    it 'is only ever owned by a placed order' do
      tax_line = described_class.new(cart: spree_carts(:empty), return_line_item: return_line, amount: 1, rate: 0.1, label: 'VAT')

      expect(tax_line).not_to be_valid
    end

    it 'never counts among the order’s own tax' do
      sale = Spree::TaxLine.create!(
        amount: 1,
        rate: 0.05,
        label: 'Tax 5%',
        provider_id: 'internal',
        order: order,
        line_item: order.line_items.first
      )
      credit = Spree::TaxLine.create!(
        amount: 1,
        rate: 0.05,
        label: 'Tax 5%',
        provider_id: 'internal',
        order: order,
        line_item: nil,
        return_line_item: return_line,
        credit: true
      )

      expect(order.tax_lines).to eq([sale])
      expect(order.post_sale_tax_lines).to eq([credit])
      expect(described_class.credits).to eq([credit])
    end

    it 'names the key each taxable class is pointed at by' do
      expect(described_class.adjustable_key_for(Spree::ExchangeLineItem)).to eq(:exchange_line_item_id)
      expect { described_class.adjustable_key_for(Spree::Order) }.to raise_error(ArgumentError)
    end
  end

  it 'is owned by a cart during checkout' do
    tax_line = described_class.create!(cart: spree_carts(:filled), line_item: spree_line_items(:filled_cart), amount: 1, rate: 0.05, label: 'Tax 5%')

    expect(tax_line.owner).to eq(tax_line.cart)
    expect(tax_line.order).to be_nil
    expect(tax_line.cart.tax_lines.reload).to include(tax_line)
  end

  describe 'taxability reason' do
    subject(:tax_line) { described_class.new(order: order, line_item: line_item, amount: 0, rate: 0, label: 'VAT') }

    it 'accepts a reason registered after boot' do
      original = described_class.taxability_reasons
      described_class.taxability_reasons = original + ['margin_scheme']

      tax_line.taxability_reason = 'margin_scheme'
      expect(tax_line).to be_valid
    ensure
      described_class.taxability_reasons = original
    end
  end
end
