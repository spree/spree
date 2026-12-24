require 'spec_helper'

RSpec.describe 'Spree::Variant carton details', type: :model do
  use_record_fixtures

  let(:store) { @default_store }
  let(:carton) do
    Spree::PackageType.create!(
      name: 'Carton',
      kind: 'carton',
      store: store,
      length: 40,
      width: 30,
      height: 25,
      dimensions_unit: 'cm',
      max_weight: 20,
      weight_unit: 'kg'
    )
  end

  describe 'the carton reference' do
    it 'accepts a carton-kind package type' do
      expect(Spree::Variant.new(
               product: spree_products(:shirt),
               sku: 'SKU-1',
               prices: [{ currency: 'USD', amount: 19.99 }],
               carton_package_type: carton
             )).to be_valid
    end

    # A pallet is what cartons stack on, not what a product is packed into.
    it 'refuses a package type of any other kind' do
      variant = Spree::Variant.new(
        product: spree_products(:shirt),
        sku: 'SKU-4',
        prices: [{ currency: 'USD', amount: 19.99 }],
        carton_package_type: Spree::PackageType.create!(name: 'Pallet', kind: 'pallet', store: store)
      )

      expect(variant).not_to be_valid
      expect(variant.errors[:carton_package_type]).to be_present
    end
  end

  describe '#carton_volume' do
    it 'reads the geometry off the shared carton row' do
      expect(Spree::Variant.new(
        product: spree_products(:shirt),
        sku: 'SKU-2',
        prices: [{ currency: 'USD', amount: 19.99 }],
        carton_package_type: carton
      ).carton_volume).to eq(BigDecimal('0.03'))
    end

    # One edit to a carton size corrects every product packed in it — the
    # reason geometry is shared rather than copied onto each variant.
    it 'follows the carton when the carton is resized' do
      variant = Spree::Variant.create!(
        product: spree_products(:shirt),
        sku: 'SKU-3',
        prices: [{ currency: 'USD', amount: 19.99 }],
        carton_package_type: carton
      )
      carton.update!(length: 80)

      expect(variant.reload.carton_volume).to eq(BigDecimal('0.06'))
    end

    it 'is nil without a carton' do
      expect(Spree::Variant.new(
        product: spree_products(:shirt),
        sku: 'SKU-4',
        prices: [{ currency: 'USD', amount: 19.99 }]
      ).carton_volume).to be_nil
    end
  end

  describe '#units_per_pallet' do
    it 'multiplies out the packing chain' do
      variant = Spree::Variant.new(
        product: spree_products(:shirt),
        sku: 'SKU-5',
        prices: [{ currency: 'USD', amount: 19.99 }],
        units_per_carton: 24,
        cartons_per_pallet: 40
      )

      expect(variant.units_per_pallet).to eq(960)
    end

    it 'is nil when either half is missing' do
      expect(Spree::Variant.new(
        product: spree_products(:shirt),
        sku: 'SKU-6',
        prices: [{ currency: 'USD', amount: 19.99 }],
        units_per_carton: 24
      ).units_per_pallet).to be_nil
      expect(Spree::Variant.new(
        product: spree_products(:cap),
        sku: 'SKU-7',
        prices: [{ currency: 'USD', amount: 19.99 }],
        cartons_per_pallet: 40
      ).units_per_pallet).to be_nil
    end
  end

  describe 'validations' do
    it 'refuses a non-positive carton weight or pallet count' do
      expect(Spree::Variant.new(
               product: spree_products(:shirt),
               sku: 'SKU-8',
               prices: [{ currency: 'USD', amount: 19.99 }],
               carton_weight: 0
             )).not_to be_valid
      expect(Spree::Variant.new(
               product: spree_products(:cap),
               sku: 'SKU-9',
               prices: [{ currency: 'USD', amount: 19.99 }],
               cartons_per_pallet: 0
             )).not_to be_valid
    end
  end

  describe '#weight_unit' do
    # The default store's unit is someone else's on a multi-store install;
    # a kilogram catalog converted as pounds misweighs every freight quote.
    it 'falls back to the variant own store, not the default store' do
      other_store = spree_stores(:other)
      stub_store_preferences(other_store, weight_unit: 'kg')
      product = Spree::Product.create!(
        name: 'Product 1',
        sku: 'PRODUCT-1',
        status: 'active',
        prices: [{ currency: 'USD', amount: 19.99 }],
        store: other_store
      )
      variant = product.default_variant
      variant.update_columns(weight_unit: nil)

      expect(variant.reload.weight_unit).to eq('kg')
    end
  end

  describe '#dimensions_unit' do
    it 'keeps the variant own unit when set' do
      expect(Spree::Variant.new(
        product: spree_products(:shirt),
        sku: 'SKU-10',
        prices: [{ currency: 'USD', amount: 19.99 }],
        dimensions_unit: 'mm'
      ).dimensions_unit).to eq('mm')
    end

    it 'follows the store unit system when unset' do
      stub_store_preferences(store, unit_system: 'metric')

      expect(spree_variants(:large_mug).dimensions_unit).to eq('cm')
    end
  end
end
