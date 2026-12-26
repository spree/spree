require 'spec_helper'

# The arrangement a marketplace actually builds: a few rates targeting
# specific products and categories, a deal or two for particular sellers, and
# a global rate for everything else.
#
# Worth pinning as one spec rather than only in pieces, because it is the
# claim the defaults make — that an operator who never touches ordering gets
# the ladder they expect, purely from creating rates in the order they think
# of them.
RSpec.describe 'a typical commission setup' do
  use_record_fixtures

  let(:store) { @default_store }
  let(:seller) { spree_sellers(:northwind) }
  let(:cameras) { Spree::Category.create!(name: 'Category 1', store: store) }
  let(:order) { spree_orders(:empty).tap { |order| order.update!(currency: 'USD') } }

  let(:promoted) { spree_products(:shirt).tap { |product| product.update!(seller: seller, categories: [cameras]) } }
  let(:camera) { spree_products(:cap).tap { |product| product.update!(seller: seller, categories: [cameras]) } }
  let(:other_goods) { spree_products(:belt).tap { |product| product.update!(seller: seller) } }
  let(:first_party) { spree_products(:scarf) }

  before do
    Spree::Seeds::CommissionRates.call
    store.commission_rates.find_by(code: Spree::Seeds::CommissionRates::DEFAULT_CODE).
      update!(enabled: true, value: 20)

    seller_deal = Spree::CommissionRate.create!(kind: 'percentage', store: store, name: 'Acme deal', value: 12)
    Spree::CommissionRules::SellerRule.create!(commission_rate: seller_deal, preferred_seller_ids: [seller.id])

    category_rate = Spree::CommissionRate.create!(kind: 'percentage', store: store, name: 'Cameras', value: 8)
    Spree::CommissionRules::CategoryRule.create!(commission_rate: category_rate, preferred_category_ids: [cameras.id])

    promo = Spree::CommissionRate.create!(kind: 'percentage', store: store, name: 'Launch promo', value: 3)
    Spree::CommissionRules::ProductRule.create!(commission_rate: promo).products << promoted
  end

  def rate_for(product)
    line = Spree::LineItem.create!(quantity: 1, order: order, variant: product.default_variant, price: 100)
    Spree::Commissions::ResolveRate.call(
      line_item: line, seller: product.seller, store: store, currency: 'USD'
    ).value
  end

  # Nobody dragged anything: each rate was created after the ones it should
  # beat, and lands above them.
  it 'orders itself from most specific to least, without being told to' do
    expect(store.commission_rates.ordered.pluck(:name)).
      to eq(['Launch promo', 'Cameras', 'Acme deal', 'Marketplace default'])
  end

  it 'charges the product rate on the promoted product' do
    expect(rate_for(promoted).value).to eq(3)
  end

  it 'charges the category rate on that seller other cameras' do
    expect(rate_for(camera).value).to eq(8)
  end

  it 'charges the seller deal on their goods outside that category' do
    expect(rate_for(other_goods).value).to eq(12)
  end

  it 'charges the marketplace rate on everything else' do
    expect(rate_for(first_party).value).to eq(20)
  end
end
