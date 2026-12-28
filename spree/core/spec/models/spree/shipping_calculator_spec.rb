require 'spec_helper'

module Spree
  describe ShippingCalculator, type: :model do
    use_record_fixtures

    subject { ShippingCalculator.new }

    let(:variant1) { spree_variants(:large_poster) }
    let(:variant2) { spree_variants(:large_mug).tap { |variant| variant.update!(prices: [{ currency: 'USD', amount: 20 }]) } }
    let(:shipment) { spree_fulfillments(:empty_parcel) }

    let(:inventory_unit1) do
      Spree::FulfillmentItem.new(
        order: spree_orders(:empty),
        fulfillment: spree_fulfillments(:empty_parcel),
        status: 'on_hand',
        quantity: 2,
        variant: variant1,
        line_item: line_item1
      )
    end
    let(:inventory_unit2) do
      Spree::FulfillmentItem.new(
        order: spree_orders(:empty),
        fulfillment: spree_fulfillments(:empty_parcel),
        status: 'on_hand',
        quantity: 1,
        variant: variant2,
        line_item: line_item2
      )
    end
    let(:inventory_units) { [inventory_unit1, inventory_unit2] }

    let(:line_item1) { Spree::LineItem.new(order: spree_orders(:other_empty), quantity: 1, variant: variant1, price: 10) }
    let(:line_item2) { Spree::LineItem.new(order: spree_orders(:third_empty), quantity: 1, variant: variant2, price: 20) }

    let(:package) do
      ::Spree::Stock::Package.new(
        spree_stock_locations(:warehouse), inventory_units.map { |iu| ::Spree::Stock::ContentItem.new(iu) }
      )
    end

    it 'computes with a shipment' do
      expect(subject).to receive(:compute_shipment).with(shipment)
      subject.compute(shipment)
    end

    it 'computes with a package' do
      expect(subject).to receive(:compute_package).with(package)
      subject.compute(package)
    end

    it 'compute_shipment must be overridden' do
      expect do
        subject.compute_shipment(shipment)
      end.to raise_error(NotImplementedError)
    end

    it 'compute_package must be overridden' do
      expect do
        subject.compute_package(package)
      end.to raise_error(NotImplementedError)
    end

    it 'calculates totals for content_items' do
      expect(subject.send(:total, package.contents)).to eq 40.00
    end

    # A delivery price is something the customer pays. Below zero it would
    # be taken off the goods instead.
    describe 'amounts below zero' do
      {
        Calculator::Shipping::FlatRate => { amount: -1 },
        Calculator::Shipping::PerItem => { amount: -1 },
        Calculator::Shipping::FlexiRate => { additional_item: -1 },
        Calculator::Shipping::PriceSack => { discount_amount: -1 },
        Calculator::Shipping::FlatPercentItemTotal => { flat_percent: -1 },
        Calculator::Shipping::DigitalDelivery => { amount: -1 }
      }.each do |calculator_class, preferences|
        it "are refused by #{calculator_class.api_type}" do
          calculator = calculator_class.new(preferences: preferences)

          expect(calculator).not_to be_valid
          expect(calculator.errors.of_kind?(:"preferred_#{preferences.keys.first}", :greater_than_or_equal_to)).to be(true)
        end
      end

      it 'are refused for any one currency of a flat rate' do
        calculator = Calculator::Shipping::FlatRate.new(preferred_amounts: { 'USD' => '5', 'EUR' => '-5' })

        expect(calculator).not_to be_valid
      end

      it 'leave the calculator as it was when one is sent' do
        calculator = Calculator::Shipping::FlatRate.new(preferred_amount: 10)

        expect { calculator.assign_preferences({ 'amount' => '-5' }) }.to raise_error(Spree::Preferences::InvalidPreferences)
        expect(calculator.preferred_amount).to eq(10)
      end

      it 'keep a delivery method from being saved' do
        delivery_method = create_delivery_method(name: 'UPS Ground 1')
        delivery_method.calculator.preferred_amount = -1

        expect(delivery_method.save).to be(false)
      end
    end
  end
end
