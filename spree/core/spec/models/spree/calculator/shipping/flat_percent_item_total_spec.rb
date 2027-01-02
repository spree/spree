require 'spec_helper'

module Spree
  module Calculator::Shipping
    describe FlatPercentItemTotal, type: :model do
      use_record_fixtures

      subject { FlatPercentItemTotal.new(preferred_flat_percent: 10) }

      let(:variant1) { spree_variants(:large_mug).tap { |variant| variant.update!(prices: [{ currency: 'USD', amount: 10.11 }]) } }
      let(:variant2) { spree_variants(:large_hoodie).tap { |variant| variant.update!(prices: [{ currency: 'USD', amount: 20.2222 }]) } }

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
      let(:inventory_unit2) { Spree::FulfillmentItem.new(status: 'on_hand', quantity: 1, variant: variant2, line_item: line_item2) }
      let(:inventory_units) { [inventory_unit1, inventory_unit2] }

      let(:line_item1) { Spree::LineItem.new(order: spree_orders(:other_empty), quantity: 1, variant: variant1, price: 10.11) }
      let(:line_item2) { Spree::LineItem.new(order: spree_orders(:third_empty), quantity: 1, variant: variant2, price: 20.2222) }

      let(:package) do
        ::Spree::Stock::Package.new(spree_stock_locations(:warehouse), inventory_units.map { |iu| ::Spree::Stock::ContentItem.new(iu) })
      end

      it 'rounds result correctly' do
        expect(subject.compute(package)).to eq(4.04)
      end

      # A cart's package has no order; the currency comes from its owner.
      it "rounds to the owner's currency" do
        allow(package).to receive(:owner).and_return(Spree::Cart.new(currency: 'JPY'))

        expect(subject.compute(package)).to eq(BigDecimal('4'))
      end
    end
  end
end
