require 'spec_helper'

RSpec.describe Spree::Variant, 'quantity rules' do
  use_record_fixtures

  let(:store) { @default_store }
  let(:variant) do
    Spree::Variant.create!(
      sku: 'SKU-1',
      prices: [{ currency: 'USD', amount: 19.99 }],
      product: spree_products(:shirt)
    )
  end

  describe 'validations' do
    it 'refuses a zero or negative rule' do
      expect(Spree::Variant.new(
               product: spree_products(:cap),
               sku: 'SKU-2',
               prices: [{ currency: 'USD', amount: 19.99 }],
               minimum_order_quantity: 0
             )).not_to be_valid
      expect(Spree::Variant.new(
               product: spree_products(:belt),
               sku: 'SKU-3',
               prices: [{ currency: 'USD', amount: 19.99 }],
               order_multiple: -1
             )).not_to be_valid
      expect(Spree::Variant.new(
               product: spree_products(:scarf),
               sku: 'SKU-4',
               prices: [{ currency: 'USD', amount: 19.99 }],
               units_per_carton: 0
             )).not_to be_valid
    end

    it 'refuses a purchase unit outside the vocabulary' do
      expect(Spree::Variant.new(
               product: spree_products(:cap),
               sku: 'SKU-5',
               prices: [{ currency: 'USD', amount: 19.99 }],
               purchase_unit: 'pallet'
             )).not_to be_valid
    end

    it 'requires a carton size when the purchase unit is cartons' do
      variant = Spree::Variant.new(
        product: spree_products(:cap),
        sku: 'SKU-6',
        prices: [{ currency: 'USD', amount: 19.99 }],
        purchase_unit: 'carton',
        units_per_carton: nil
      )

      expect(variant).not_to be_valid
      expect(variant.errors[:units_per_carton]).to be_present
    end

    # An order multiple that straddles carton boundaries can never ship whole,
    # so the merchant hears about it at edit time.
    it 'refuses an order multiple that does not line up with the carton' do
      expect(Spree::Variant.new(
               product: spree_products(:cap),
               sku: 'SKU-7',
               prices: [{ currency: 'USD', amount: 19.99 }],
               order_multiple: 24,
               units_per_carton: 20
             )).not_to be_valid
    end

    it 'accepts a multiple that divides the carton or is a multiple of it' do
      expect(Spree::Variant.new(
               product: spree_products(:cap),
               sku: 'SKU-8',
               prices: [{ currency: 'USD', amount: 19.99 }],
               order_multiple: 12,
               units_per_carton: 24
             )).to be_valid
      expect(Spree::Variant.new(
               product: spree_products(:belt),
               sku: 'SKU-9',
               prices: [{ currency: 'USD', amount: 19.99 }],
               order_multiple: 48,
               units_per_carton: 24
             )).to be_valid
    end
  end

  describe '#quantity_rule' do
    it 'reads the variant columns' do
      variant.update!(minimum_order_quantity: 48, order_multiple: 24)

      expect(variant.quantity_rule.minimum).to eq(48)
      expect(variant.quantity_rule.multiple).to eq(24)
    end

    it 'is unrestricted when the columns are empty' do
      expect(variant.quantity_rule).to be_unrestricted
    end
  end

  describe '#sold_by_carton? and #cartons_for' do
    it 'counts part cartons as whole ones' do
      variant.update!(purchase_unit: 'carton', units_per_carton: 24)

      expect(variant).to be_sold_by_carton
      expect(variant.cartons_for(48)).to eq(2)
      expect(variant.cartons_for(25)).to eq(2)
    end

    it 'answers nothing without a carton size' do
      expect(variant.cartons_for(48)).to be_nil
      expect(variant).not_to be_sold_by_carton
    end
  end
end
