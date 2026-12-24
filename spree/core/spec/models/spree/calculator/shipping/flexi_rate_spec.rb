require 'spec_helper'

module Spree
  module Calculator::Shipping
    describe FlexiRate, type: :model do
      use_record_fixtures

      let(:variant1) { spree_variants(:large_poster) }
      let(:variant2) { spree_variants(:large_mug).tap { |variant| variant.update!(prices: [{ currency: 'USD', amount: 20 }]) } }

      let(:package) do
        ::Spree::Stock::Package.new(spree_stock_locations(:warehouse)).tap do |package|
          package.add_multiple(Array.new(4) { ::Spree::FulfillmentItem.new(quantity: 1, status: 'on_hand', variant: variant1) })
          package.add_multiple(Array.new(6) { ::Spree::FulfillmentItem.new(quantity: 1, status: 'on_hand', variant: variant2) })
        end
      end

      let(:subject) { FlexiRate.new }

      context 'compute' do
        it 'computes amount correctly when all fees are 0' do
          expect(subject.compute(package).round(2)).to eq(0.0)
        end

        it 'computes amount correctly when first_item has a value' do
          subject.preferred_first_item = 1.0
          expect(subject.compute(package).round(2)).to eq(1.0)
        end

        it 'computes amount correctly when additional_items has a value' do
          subject.preferred_additional_item = 1.0
          expect(subject.compute(package).round(2)).to eq(9.0)
        end

        it 'computes amount correctly when additional_items and first_item have values' do
          subject.preferred_first_item = 5.0
          subject.preferred_additional_item = 1.0
          expect(subject.compute(package).round(2)).to eq(14.0)
        end

        it 'computes amount correctly when additional_items and first_item have values AND max items has value' do
          subject.preferred_first_item = 5.0
          subject.preferred_additional_item = 1.0
          subject.preferred_max_items = 3
          expect(subject.compute(package).round(2)).to eq(7.0)
        end
      end
    end
  end
end
