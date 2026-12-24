require 'spec_helper'

RSpec.describe Spree::CommissionRules::ProductRule do
  use_record_fixtures


  it_behaves_like 'type labels'

  let(:store) { @default_store }
  let(:rate) { Spree::CommissionRate.create!(name: 'Commission rate 1', kind: 'percentage', value: 10, store: store) }
  let(:rule) { described_class.create!(commission_rate: rate) }

  # The sibling rules name their records through an id preference, which
  # raises on a foreign id. This one holds records, so it refuses on save
  # instead — a rate must not be narrowed to another marketplace's catalog.
  it 'refuses a product from another store' do
    rule.products = [Spree::Product.create!(
      name: 'Product 1',
      sku: 'PRODUCT-1',
      status: 'active',
      prices: [{ currency: 'USD', amount: 19.99 }],
      store: spree_stores(:other)
    )]

    expect(rule).not_to be_valid
    expect(rule.errors[:products].first).to match(/belong to this store/)
  end

  it 'accepts a product from its own store' do
    rule.products = [spree_products(:shirt)]

    expect(rule).to be_valid
  end

  it 'refuses a mixed list' do
    rule.products = [spree_products(:shirt), Spree::Product.create!(
      name: 'Product 2',
      sku: 'PRODUCT-2',
      status: 'active',
      prices: [{ currency: 'USD', amount: 19.99 }],
      store: spree_stores(:other)
    )]

    expect(rule).not_to be_valid
  end

  it 'matches a sale of a chosen product' do
    product = spree_products(:shirt)
    rule.products = [product]
    rule.save!

    context = Spree::Commissions::Context.new(
      seller: spree_sellers(:northwind),
      order: spree_orders(:empty),
      line_item: Spree::LineItem.create!(
        order: spree_orders(:other_empty),
        quantity: 1,
        price: 10,
        variant: product.default_variant
      )
    )

    expect(rule.applicable?(context)).to be true
  end
end
