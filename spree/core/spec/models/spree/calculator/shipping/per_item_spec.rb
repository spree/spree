require 'spec_helper'

module Spree
  module Calculator::Shipping
    describe PerItem, type: :model do
      use_record_fixtures

      subject { PerItem.new(preferred_amount: 10) }

      let(:variant1) do
        Spree::Variant.new(
          product: spree_products(:shirt),
          sku: 'SKU-1',
          prices: [{ currency: 'USD', amount: 19.99 }]
        )
      end
      let(:variant2) do
        Spree::Variant.new(
          product: spree_products(:cap),
          sku: 'SKU-2',
          prices: [{ currency: 'USD', amount: 19.99 }]
        )
      end

      let(:package) do
        ::Spree::Stock::Package.new(spree_stock_locations(:warehouse)).tap do |package|
          package.add_multiple(Array.new(5) { ::Spree::FulfillmentItem.new(quantity: 1, status: 'on_hand', variant: variant1) })
          package.add_multiple(Array.new(3) { ::Spree::FulfillmentItem.new(quantity: 1, status: 'on_hand', variant: variant2) })
        end
      end

      it 'correctly calculates per item shipping' do
        expect(subject.compute(package).to_f).to eq(80) # 5 x 10 + 3 x 10
      end
    end
  end
end
