require 'spec_helper'

module Spree
  module Calculator::Shipping
    describe PriceSack do
      use_record_fixtures

      subject(:calculator) do
        calculator = PriceSack.new
        calculator.preferred_minimal_amount = 5
        calculator.preferred_normal_amount = 10
        calculator.preferred_discount_amount = 1
        calculator
      end

      let(:line_item) do
        Spree::LineItem.new(
          order: spree_orders(:empty),
          quantity: 1,
          variant: variant,
          price: variant.amount_in(variant.cost_currency)
        )
      end
      let(:variant) { spree_variants(:large_mug).tap { |variant| variant.update!(prices: [{ currency: 'USD', amount: 2 }]) } }

      let(:normal_package) do
        iu = Spree::FulfillmentItem.new(
          order: spree_orders(:other_empty),
          fulfillment: spree_fulfillments(:empty_parcel),
          status: 'on_hand',
          quantity: 2,
          variant: variant,
          line_item: line_item
        )
        ::Spree::Stock::Package.new(spree_stock_locations(:warehouse), [::Spree::Stock::ContentItem.new(iu)])
      end

      let(:discount_package) do
        iu = Spree::FulfillmentItem.new(status: 'on_hand', quantity: 4, variant: variant, line_item: line_item)
        ::Spree::Stock::Package.new(spree_stock_locations(:warehouse), [::Spree::Stock::ContentItem.new(iu)])
      end

      it 'computes the correct amount' do
        expect(calculator.compute(normal_package)).to eq(calculator.preferred_normal_amount)
        expect(calculator.compute(discount_package)).to eq(calculator.preferred_discount_amount)
      end
    end
  end
end
