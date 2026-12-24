require 'spec_helper'

RSpec.describe Spree::Calculator::Shipping::FlatRate, type: :model do
  use_record_fixtures

  describe 'per-currency amounts' do
    subject { described_class.new(preferred_amount: 5, preferred_currency: 'USD') }

    let(:usd_package) { double(currency: 'USD', weight: 1, item_total: 50) }
    let(:eur_package) { double(currency: 'EUR', weight: 1, item_total: 50) }

    it 'quotes from the per-currency amounts alone once they hold one, hiding every other currency' do
      subject.preferred_amounts = { 'EUR' => 4 }

      expect(subject.compute_package(eur_package)).to eq(4)
      expect(subject.compute_package(usd_package)).to be_nil
      expect(subject.supports_currency?('USD')).to be false
      expect(subject.supports_currency?('GBP')).to be false
    end

    it 'never reads the untouched single amount as a price beside the per-currency amounts' do
      calculator = described_class.new(preferred_amounts: { 'EUR' => 4 })

      expect(calculator.supports_currency?(calculator.preferred_currency)).to be false
    end

    it 'quotes nothing for a blank single amount' do
      subject.preferred_amount = nil

      expect(subject.supports_currency?('USD')).to be false
    end

    it 'keeps the legacy single amount+currency pair working unchanged' do
      expect(subject.compute_package(usd_package)).to eq(5)
      expect(subject.supports_currency?('EUR')).to be false
      expect(subject.compute_package(eur_package)).to be_nil
    end

    it 'lets the per-currency hash override the legacy amount for the same currency' do
      subject.preferred_amounts = { 'usd' => 7 }

      expect(subject.compute_package(usd_package)).to eq(7)
    end
  end

  let(:variant1) do
    Spree::Variant.create!(
      product: spree_products(:shirt),
      sku: 'SKU-1',
      prices: [{ currency: 'USD', amount: 10 }],
      weight: 0.75
    )
  end
  let(:variant2) { spree_variants(:large_mug).tap { |variant| variant.update!(prices: [{ currency: 'USD', amount: 15 }], weight: 2.5) } }

  let(:line_item1) { Spree::LineItem.new(order: spree_orders(:empty), quantity: 1, variant: variant1, price: 10) }
  let(:line_item2) { Spree::LineItem.new(order: spree_orders(:other_empty), quantity: 1, variant: variant2, price: 15) }

  let(:inventory_unit1) do
    Spree::FulfillmentItem.new(
      order: spree_orders(:third_empty),
      fulfillment: spree_fulfillments(:empty_parcel),
      status: 'on_hand',
      quantity: 2,
      variant: variant1,
      line_item: line_item1
    )
  end
  let(:inventory_unit2) { Spree::FulfillmentItem.new(status: 'on_hand', quantity: 1, variant: variant2, line_item: line_item2) }
  let(:inventory_units) { [inventory_unit1, inventory_unit2] }

  let(:package) { Spree::Stock::Package.new(spree_stock_locations(:warehouse), inventory_units.map { |iu| Spree::Stock::ContentItem.new(iu) }) }

  context 'without any constraints' do
    let(:calculator) { described_class.new(preferred_amount: 5) }

    it 'returns the amount' do
      expect(calculator.compute(package)).to eq(5)
    end
  end

  context 'with weight constraints' do
    before { allow(Spree::Deprecation).to receive(:warn) }

    let(:calculator_1) { described_class.new(preferred_amount: 5, preferred_minimum_weight: 2, preferred_maximum_weight: 4) }
    let(:calculator_2) { described_class.new(preferred_amount: 5, preferred_minimum_weight: 4, preferred_maximum_weight: 8) }

    let(:calculator_3) { described_class.new(preferred_amount: 5, preferred_minimum_weight: nil, preferred_maximum_weight: 4) }
    let(:calculator_4) { described_class.new(preferred_amount: 5, preferred_minimum_weight: nil, preferred_maximum_weight: 3) }

    let(:calculator_5) { described_class.new(preferred_amount: 5, preferred_minimum_weight: 3, preferred_maximum_weight: nil) }
    let(:calculator_6) { described_class.new(preferred_amount: 5, preferred_minimum_weight: 4, preferred_maximum_weight: nil) }
    let(:calculator_7) { described_class.new(preferred_amount: 5, preferred_minimum_weight: 5, preferred_maximum_weight: nil) }

    it 'returns amount based on the contents item total' do
      expect(calculator_1.compute(package)).to eq(5.00)
      expect(calculator_2.compute(package)).to be_nil

      expect(calculator_3.compute(package)).to eq(5.00)
      expect(calculator_4.compute(package)).to be_nil

      expect(calculator_5.compute(package)).to eq(5.00)
      expect(calculator_6.compute(package)).to be_nil
      expect(calculator_7.compute(package)).to be_nil
      expect(Spree::Deprecation).to have_received(:warn).with(/`minimum_weight` is deprecated/).at_least(:once)
    end
  end

  context 'with price constraints' do
    before { allow(Spree::Deprecation).to receive(:warn) }

    let(:calculator_1) { described_class.new(preferred_amount: 5, preferred_minimum_item_total: 20, preferred_maximum_item_total: 35) }
    let(:calculator_2) { described_class.new(preferred_amount: 5, preferred_minimum_item_total: 35, preferred_maximum_item_total: 80) }

    let(:calculator_3) { described_class.new(preferred_amount: 5, preferred_minimum_item_total: nil, preferred_maximum_item_total: 35) }
    let(:calculator_4) { described_class.new(preferred_amount: 5, preferred_minimum_item_total: nil, preferred_maximum_item_total: 34) }

    let(:calculator_5) { described_class.new(preferred_amount: 5, preferred_minimum_item_total: 34, preferred_maximum_item_total: nil) }
    let(:calculator_6) { described_class.new(preferred_amount: 5, preferred_minimum_item_total: 35, preferred_maximum_item_total: nil) }
    let(:calculator_7) { described_class.new(preferred_amount: 5, preferred_minimum_item_total: 36, preferred_maximum_item_total: nil) }

    it 'returns amount based on the contents weight' do
      expect(calculator_1.compute(package)).to eq(5.00)
      expect(calculator_2.compute(package)).to be_nil

      expect(calculator_3.compute(package)).to eq(5.00)
      expect(calculator_4.compute(package)).to be_nil

      expect(calculator_5.compute(package)).to eq(5.00)
      expect(calculator_6.compute(package)).to be_nil
      expect(calculator_7.compute(package)).to be_nil
      expect(Spree::Deprecation).to have_received(:warn).with(/`minimum_item_total` is deprecated/).at_least(:once)
    end
  end

  context 'with both weight and price constraints' do
    before { allow(Spree::Deprecation).to receive(:warn) }

    let(:calculator_1) do
      described_class.new(
        preferred_amount: 5,
        preferred_minimum_item_total: 20, preferred_maximum_item_total: 35,
        preferred_minimum_weight: 2, preferred_maximum_weight: 4
      )
    end

    let(:calculator_2) do
      described_class.new(
        preferred_amount: 5,
        preferred_minimum_item_total: 35, preferred_maximum_item_total: 80,
        preferred_minimum_weight: 2, preferred_maximum_weight: 4
      )
    end

    let(:calculator_3) do
      described_class.new(
        preferred_amount: 5,
        preferred_minimum_item_total: 20, preferred_maximum_item_total: 35,
        preferred_minimum_weight: 4, preferred_maximum_weight: 8
      )
    end

    it 'returns amount based on the contents weight and price' do
      expect(calculator_1.compute(package)).to eq(5.00)
      expect(calculator_2.compute(package)).to be_nil
      expect(calculator_3.compute(package)).to be_nil
    end
  end
end
