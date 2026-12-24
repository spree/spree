require 'spec_helper'

# "Blue and XL" has to mean a product that sells a blue XL, not one that sells
# a blue small beside a red XL. This was already wrong before sellers shared a
# catalog; sharing one only makes the wrong answer more common.
describe Spree::Product, '.with_option_value_ids', type: :model do
  use_record_fixtures

  let(:store) { @default_store }
  let(:color) { Spree::OptionType.create!(name: 'shirt-color', label: 'Color') }
  let(:size) { Spree::OptionType.create!(name: 'shirt-size', label: 'Size') }

  let(:blue) { Spree::OptionValue.create!(option_type: color, name: 'blue', label: 'Blue') }
  let(:red) { Spree::OptionValue.create!(option_type: color, name: 'red', label: 'Red') }
  let(:small) { Spree::OptionValue.create!(option_type: size, name: 'small', label: 'S') }
  let(:xl) { Spree::OptionValue.create!(option_type: size, name: 'xl', label: 'XL') }

  let(:product) { spree_products(:shirt) }

  before { product.variants.destroy_all }

  it 'matches a product that sells one variant carrying both values' do
    Spree::Variant.create!(
      sku: 'SKU-1',
      prices: [{ currency: 'USD', amount: 19.99 }],
      product: product,
      option_values: [blue, xl]
    )

    expect(described_class.with_option_value_ids(blue.id, xl.id)).to include(product)
  end

  it 'does not match a product whose values live on different variants' do
    Spree::Variant.create!(
      sku: 'SKU-2',
      prices: [{ currency: 'USD', amount: 19.99 }],
      product: product,
      option_values: [blue, small]
    )
    Spree::Variant.create!(sku: 'SKU-3', prices: [{ currency: 'USD', amount: 19.99 }], product: product, option_values: [red, xl])

    expect(described_class.with_option_value_ids(blue.id, xl.id)).not_to include(product)
  end

  it 'still ORs within one axis' do
    Spree::Variant.create!(sku: 'SKU-4', prices: [{ currency: 'USD', amount: 19.99 }], product: product, option_values: [red, xl])

    expect(described_class.with_option_value_ids(blue.id, red.id)).to include(product)
  end

  it 'ORs within an axis and ANDs across them, on one variant' do
    Spree::Variant.create!(sku: 'SKU-5', prices: [{ currency: 'USD', amount: 19.99 }], product: product, option_values: [red, xl])

    expect(described_class.with_option_value_ids(blue.id, red.id, xl.id)).to include(product)
    expect(described_class.with_option_value_ids(blue.id, red.id, small.id)).not_to include(product)
  end

  # Every pair holding somewhere is not one variant holding them all — the
  # case a pairwise encoding gets wrong, and the reason the search providers
  # have to answer this identically.
  context 'with three option types' do
    let(:condition) { Spree::OptionType.create!(name: 'shirt-condition', label: 'Condition') }
    let(:used) { Spree::OptionValue.create!(option_type: condition, name: 'used', label: 'Used') }
    let(:brand_new) { Spree::OptionValue.create!(option_type: condition, name: 'new', label: 'New') }

    before do
      Spree::Variant.create!(
        sku: 'SKU-6',
        prices: [{ currency: 'USD', amount: 19.99 }],
        product: product,
        option_values: [blue, xl, used]
      )
      Spree::Variant.create!(
        sku: 'SKU-7',
        prices: [{ currency: 'USD', amount: 19.99 }],
        product: product,
        option_values: [blue, small, brand_new]
      )
      Spree::Variant.create!(
        sku: 'SKU-8',
        prices: [{ currency: 'USD', amount: 19.99 }],
        product: product,
        option_values: [red, xl, brand_new]
      )
    end

    it 'rejects a product whose three values only hold pairwise' do
      expect(described_class.with_option_value_ids(blue.id, xl.id, brand_new.id)).not_to include(product)
    end

    it 'matches when one variant carries all three' do
      expect(described_class.with_option_value_ids(blue.id, xl.id, used.id)).to include(product)
    end
  end

  it 'matches on a single value' do
    Spree::Variant.create!(
      sku: 'SKU-9',
      prices: [{ currency: 'USD', amount: 19.99 }],
      product: product,
      option_values: [blue, small]
    )

    expect(described_class.with_option_value_ids(blue.id)).to include(product)
    expect(described_class.with_option_value_ids(red.id)).not_to include(product)
  end

  it 'accepts prefixed ids' do
    Spree::Variant.create!(
      sku: 'SKU-10',
      prices: [{ currency: 'USD', amount: 19.99 }],
      product: product,
      option_values: [blue, xl]
    )

    expect(described_class.with_option_value_ids(blue.prefixed_id, xl.prefixed_id)).to include(product)
  end

  it 'ignores a deleted variant that would otherwise satisfy the filter' do
    variant = Spree::Variant.create!(
      sku: 'SKU-11',
      prices: [{ currency: 'USD', amount: 19.99 }],
      product: product,
      option_values: [blue, xl]
    )
    variant.destroy

    expect(described_class.with_option_value_ids(blue.id, xl.id)).not_to include(product)
  end

  context 'when two sellers list variants on one product' do
    let(:seller) { spree_sellers(:northwind) }

    it 'does not credit one seller\'s colour to another seller\'s size' do
      Spree::Variant.create!(
        sku: 'SKU-12',
        prices: [{ currency: 'USD', amount: 19.99 }],
        product: product,
        option_values: [blue, small]
      )
      Spree::Variant.create!(
        sku: 'SKU-13',
        prices: [{ currency: 'USD', amount: 19.99 }],
        product: product,
        seller: seller,
        option_values: [red, xl]
      )

      expect(described_class.with_option_value_ids(blue.id, xl.id)).not_to include(product)
    end
  end
end
