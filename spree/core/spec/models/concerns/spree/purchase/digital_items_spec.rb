require 'spec_helper'

RSpec.shared_examples 'a digital items host' do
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

  def digital_variant
    Spree::Variant.create!(
      sku: "SKU-#{SecureRandom.hex(3)}",
      prices: [{ currency: 'USD', amount: 19.99 }],
      digitals: [Spree::DigitalAsset.create!(variant: spree_variants(:shirt), attachment: attachable_fixture('thinking-cat.jpg'))],
      product: digital_product
    )
  end

  context 'line_item analysis' do
    it 'understands that an empty record is not digital' do
      expect(record.digital?).to be false
    end

    it 'understands that not all products are digital' do
      3.times { add_line_item(record, digital_variant, 1) }
      add_line_item(record, Spree::Variant.create!(
                              product: spree_products(:belt),
                              sku: 'SKU-2',
                              prices: [{ currency: 'USD', amount: 19.99 }],
                              digitals: [Spree::DigitalAsset.create!(variant: spree_variants(:cap),
                                                                     attachment: attachable_fixture('thinking-cat.jpg'))]
                            ), 1) # analog product with assets

      expect(record.digital?).to be false
    end
  end

  describe '#digital?/#some_digital?' do
    it 'returns true/true when every item is digital' do
      3.times { add_line_item(record, digital_variant, 1) }

      expect(record).to be_digital
      expect(record).to be_some_digital
    end

    it 'returns false/true for a mixed record' do
      2.times { add_line_item(record, digital_variant, 1) }
      add_line_item(record, spree_variants(:large_mug), 1)

      expect(record).not_to be_digital
      expect(record).to be_some_digital
    end

    it 'returns false/false for an exclusively non-digital record' do
      3.times do
        add_line_item(record, Spree::Variant.create!(
                                product: spree_products(:cap),
                                sku: "SKU-#{SecureRandom.hex(3)}",
                                prices: [{ currency: 'USD', amount: 19.99 }]
                              ), 1)
      end

      expect(record).not_to be_digital
      expect(record).not_to be_some_digital
    end
  end

  describe '#with_digital_assets? / #digital_line_items' do
    it 'detects items carrying digital assets' do
      expect(record.with_digital_assets?).to be false

      add_line_item(record, spree_variants(:large_mug), 1)
      add_line_item(record, digital_variant, 1)

      expect(record.with_digital_assets?).to be true
      expect(record.digital_line_items.count).to eq(1)
    end
  end

  describe '#digital_links' do
    let(:digital_assets) do
      2.times.map do
        Spree::DigitalAsset.create!(
          variant: spree_variants(:cap),
          attachment: attachable_fixture('thinking-cat.jpg')
        )
      end
    end

    it 'correctly loads the links' do
      digital_assets.each do |digital_asset|
        add_line_item(record, Spree::Variant.create!(
                                product: spree_products(:belt),
                                sku: "SKU-#{SecureRandom.hex(3)}",
                                prices: [{ currency: 'USD', amount: 19.99 }],
                                digital_assets: [digital_asset]
                              ), 1)
      end
      add_line_item(record, spree_variants(:large_mug), 1)
      expected_links = record.digital_line_items.map do |line_item|
        Spree::DigitalLink.create!(line_item: line_item, digital_asset: line_item.variant.digital_assets.first)
      end
      Spree::DigitalLink.create!(
        digital_asset: Spree::DigitalAsset.create!(variant: spree_variants(:scarf), attachment: attachable_fixture('thinking-cat.jpg')),
        line_item: spree_line_items(:unpacked)
      )

      expect(expected_links.size).to eq(2)
      expect(record.digital_links).to match_array(expected_links)
    end
  end

  describe '#delivery_step_required?' do
    it 'is false for an empty record — nothing to deliver yet' do
      expect(record.delivery_step_required?).to be false
    end

    it 'is false for an all-digital record — the provider fulfills without a selection' do
      add_line_item(record, digital_variant, 1)
      expect(record.delivery_step_required?).to be false
    end

    it 'is true once any item needs a delivery choice' do
      add_line_item(record, digital_variant, 1)
      add_line_item(record, spree_variants(:large_mug), 1)
      expect(record.delivery_step_required?).to be true
    end
  end
end

RSpec.describe Spree::Purchase::DigitalItems do
  use_record_fixtures

  let(:store) { @default_store }

  context 'included in Spree::Cart' do
    let(:record) { spree_carts(:empty) }

    def add_line_item(cart, variant, quantity)
      result = Spree::Carts::AddItem.call(cart: cart, variant: variant, quantity: quantity)
      raise result.error.to_s if result.failure?
    end

    it_behaves_like 'a digital items host'
  end

  context 'included in Spree::Order' do
    let(:record) { spree_orders(:empty) }

    def add_line_item(order, variant, quantity)
      result = Spree::Orders::AddItem.call(order: order, variant: variant, quantity: quantity)
      raise result.error.to_s if result.failure?
    end

    it_behaves_like 'a digital items host'
  end
end
