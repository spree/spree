require 'spec_helper'

RSpec.describe Spree::Catalogs::SetProductTerms do
  use_record_fixtures

  let(:store) { @default_store }
  let(:catalog) { Spree::Catalog.create!(name: 'Wholesale Catalog 1', active: true, store: store) }
  let(:product) { spree_products(:shirt) }

  def apply(terms)
    described_class.call(catalog: catalog, terms: terms)
  end

  it 'writes a product pair to every one of its variants' do
    Spree::Variant.create!(sku: 'SKU-1', prices: [{ currency: 'USD', amount: 19.99 }], product: product)

    apply(product => { minimum_order_quantity: 48, order_multiple: 24 })

    rules = catalog.quantity_rules.reload
    expect(rules.count).to eq(product.variants.count)
    expect(rules.map(&:minimum_order_quantity).uniq).to eq([48])
  end

  # A term with nothing to apply to is not a state worth reaching.
  it 'adds a product that is not yet in the assortment' do
    expect { apply(product => { minimum_order_quantity: 48 }) }.
      to change { catalog.products.reload.count }.by(1)
  end

  it 'leaves a product already curated where it is' do
    catalog.add_products([product.id])

    expect { apply(product => { minimum_order_quantity: 48 }) }.
      not_to change { catalog.products.reload.count }
  end

  # An empty pair on the row is the merchant clearing the exception.
  it 'clears a product\'s terms when both fields are blank' do
    apply(product => { minimum_order_quantity: 48, order_multiple: 24 })

    apply(product => { minimum_order_quantity: '', order_multiple: nil })

    expect(catalog.quantity_rules.reload).to be_empty
  end

  it 'keeps one field when only the other is stated' do
    apply(product => { minimum_order_quantity: 48, order_multiple: nil })

    rule = catalog.quantity_rules.reload.first
    expect(rule.minimum_order_quantity).to eq(48)
    expect(rule.order_multiple).to be_nil
  end

  it 'updates terms already stated rather than duplicating them' do
    apply(product => { minimum_order_quantity: 48, order_multiple: 24 })

    expect { apply(product => { minimum_order_quantity: 96, order_multiple: 48 }) }.
      not_to change { catalog.quantity_rules.reload.count }

    expect(catalog.quantity_rules.reload.map(&:minimum_order_quantity).uniq).to eq([96])
  end

  it 'refuses a product from another store' do
    foreign = Spree::Product.create!(
      name: 'Product 1',
      sku: 'PRODUCT-1',
      status: 'active',
      prices: [{ currency: 'USD', amount: 19.99 }],
      store: spree_stores(:other)
    )

    result = apply(foreign => { minimum_order_quantity: 48 })

    expect(result).to be_failure
    expect(catalog.quantity_rules.reload).to be_empty
  end

  # The set applies whole or not at all: a partial write would leave the
  # agreement in a state the merchant never asked for, and the products would
  # have been added on the way.
  it 'rolls the whole set back when one product\'s terms are unusable' do
    other = spree_products(:cap)

    result = apply(
      product => { minimum_order_quantity: 48 },
      other => { minimum_order_quantity: -5 }
    )

    expect(result).to be_failure
    expect(catalog.quantity_rules.reload).to be_empty
    expect(catalog.products.reload).to be_empty
  end

  # Coercing would save a different rule than the one typed — the same silent
  # adjustment the whole feature exists to prevent.
  it 'refuses a fractional quantity rather than truncating it' do
    result = apply(product => { minimum_order_quantity: '2.5' })

    expect(result).to be_failure
    expect(catalog.quantity_rules.reload).to be_empty
  end

  it 'does nothing for an empty payload' do
    expect(apply({})).to be_success
  end
end
