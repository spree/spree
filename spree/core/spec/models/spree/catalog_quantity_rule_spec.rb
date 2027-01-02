require 'spec_helper'

RSpec.describe Spree::CatalogQuantityRule do
  use_record_fixtures

  let(:store) { @default_store }
  let(:catalog) { Spree::Catalog.create!(name: 'Wholesale Catalog 1', active: true, store: store) }
  let(:variant) { create_variant(sku: 'SKU-1', product: spree_products(:shirt)) }

  it 'refuses a row that states neither field' do
    rule = Spree::CatalogQuantityRule.new(catalog: catalog, variant: variant, minimum_order_quantity: nil, order_multiple: nil)

    expect(rule).not_to be_valid
    expect(rule.errors[:base]).to be_present
  end

  it 'accepts a row stating only one field' do
    rule = Spree::CatalogQuantityRule.new(catalog: catalog, variant: variant, minimum_order_quantity: 48, order_multiple: nil)

    expect(rule).to be_valid
  end

  it 'refuses a variant belonging to another store' do
    foreign = create_variant(
      sku: 'SKU-1',
      product: spree_products(:elsewhere)
    )
    rule = Spree::CatalogQuantityRule.new(minimum_order_quantity: 12, catalog: catalog, variant: foreign)

    expect(rule).not_to be_valid
    expect(rule.errors[:variant]).to be_present
  end

  # Terms go with the products they were stated for: left behind, a merchant
  # who removes a SKU and later re-adds it gets the old minimum back.
  it 'is removed when its product leaves the assortment' do
    catalog.add_products([variant.product_id])
    Spree::CatalogQuantityRule.create!(minimum_order_quantity: 12, catalog: catalog, variant: variant)

    catalog.remove_products([variant.product_id])

    expect(catalog.quantity_rules.reload).to be_empty
  end
end
