require 'spec_helper'

RSpec.describe Spree::Calculator::Shipping::DigitalDelivery do
  use_record_fixtures

  subject { Spree::Calculator::Shipping::DigitalDelivery.new }

  describe '#compute_package' do
    it 'quotes the package currency from the per-currency amounts' do
      subject.preferred_amounts = { 'EUR' => 3.5 }

      expect(subject.compute_package(double(currency: 'EUR'))).to eq(3.5)
    end

    it 'falls back to the legacy single amount for its own currency' do
      subject.preferred_amount = 2
      subject.preferred_currency = 'USD'

      expect(subject.compute_package(double(currency: 'USD'))).to eq(2)
      expect(subject.compute_package(double(currency: 'EUR'))).to be_nil
    end
  end

  describe '#available?' do
    let(:digital_product) do
      Spree::Product.create!(
        name: 'Ebook 1',
        sku: 'EBOOK-1',
        status: 'active',
        prices: [{ currency: 'USD', amount: 19.99 }],
        track_inventory: false,
        delivery_profile: Spree::DeliveryProfiles::Digital.find_or_create_by!(store: @default_store, name: 'Digital')
      )
    end

    let(:digital_order) do
      order = spree_orders(:empty)
      variants = 3.times.map do
        Spree::Variant.create!(
          sku: "SKU-#{SecureRandom.hex(3)}",
          prices: [{ currency: 'USD', amount: 19.99 }],
          digitals: [Spree::DigitalAsset.create!(variant: spree_variants(:shirt), attachment: attachable_fixture('thinking-cat.jpg'))],
          product: digital_product
        )
      end
      package = Spree::Stock::Package.new(Spree::StockLocation.create!(
                                            name: 'Location 1',
                                            country_code: 'US',
                                            state_code: 'NY',
                                            active: true,
                                            backorderable_default: true,
                                            propagate_all_variants: false
                                          ), [])
      variants.each do |v|
        add_line_item_to_order(order, v, 1)
        order.rebuild_fulfillments!
        package.add(order.inventory_units.where(variant_id: v.id).first, 1)
      end
      package
    end

    let(:mixed_order) do
      order = spree_orders(:other_empty)
      variants = 2.times.map do
        Spree::Variant.create!(
          sku: "SKU-#{SecureRandom.hex(3)}",
          prices: [{ currency: 'USD', amount: 19.99 }],
          digitals: [Spree::DigitalAsset.create!(variant: spree_variants(:cap), attachment: attachable_fixture('thinking-cat.jpg'))],
          product: digital_product
        )
      end
      variants << spree_variants(:large_mug)
      package = Spree::Stock::Package.new(Spree::StockLocation.create!(
                                            name: 'Location 2',
                                            country_code: 'US',
                                            state_code: 'NY',
                                            active: true,
                                            backorderable_default: true,
                                            propagate_all_variants: false
                                          ), [])
      variants.each do |v|
        add_line_item_to_order(order, v, 1)
        order.rebuild_fulfillments!
        package.add(order.inventory_units.where(variant_id: v.id).first, 1)
      end
      package
    end

    let(:non_digital_order) do
      order = spree_orders(:third_empty)
      variants = 3.times.map do
        Spree::Variant.create!(
          product: spree_products(:belt),
          sku: "SKU-#{SecureRandom.hex(3)}",
          prices: [{ currency: 'USD', amount: 19.99 }]
        )
      end
      package = Spree::Stock::Package.new(Spree::StockLocation.create!(
                                            name: 'Location 3',
                                            country_code: 'US',
                                            state_code: 'NY',
                                            active: true,
                                            backorderable_default: true,
                                            propagate_all_variants: false
                                          ), [])
      variants.each do |v|
        add_line_item_to_order(order, v, 1)
        order.rebuild_fulfillments!
        package.add(order.inventory_units.where(variant_id: v.id).first, 1)
      end
      package
    end

    it 'returns true for a digital order' do
      expect(subject.available?(digital_order)).to be true
    end

    it 'returns false for a mixed order' do
      expect(subject.available?(mixed_order)).to be false
    end

    it 'returns false for an exclusively non-digital order' do
      expect(subject.available?(non_digital_order)).to be false
    end
  end

  def add_line_item_to_order(order, variant, quantity)
    Spree::Orders::AddItem.call(order: order, variant: variant, quantity: quantity)
  end
end
