require 'spec_helper'

RSpec.describe Spree::Promotion::Rules::Collection, type: :model do
  use_record_fixtures

  let(:store) { @default_store }
  let(:promotion) { Spree::Promotion.create!(name: 'Promo', code: 'CODE-1', starts_at: 1.hour.ago, store: store) }
  let(:rule) { described_class.create!(promotion: promotion, collection_ids: [summer.prefixed_id]) }
  let(:summer) { Spree::Collection.create!(name: 'Collection 1', store: store) }
  let(:winter) { Spree::Collection.create!(name: 'Collection 2', store: store) }
  let(:in_summer) { spree_products(:shirt) }
  let(:in_winter) { spree_products(:cap) }
  let(:order) { spree_orders(:draft) }

  before do
    Spree::Collections::AddProducts.call(collections: [summer], products: [in_summer])
    Spree::Collections::AddProducts.call(collections: [winter], products: [in_winter])
  end

  def order_with(*products)
    allow(order).to receive(:product_ids).and_return(products.map(&:id))
    order
  end

  def line_item_for(product)
    Spree::LineItem.new(variant: product.default_variant)
  end

  it 'is eligible when the order has a product from a collection' do
    expect(rule).to be_eligible(order_with(in_summer))
    expect(rule).not_to be_eligible(order_with(in_winter))
  end

  it 'reads a changed selection on the same instance' do
    expect(rule.eligible_collection_ids).to eq([summer.id])

    rule.update!(collection_ids: [winter.id])

    expect(rule.eligible_collection_ids).to eq([winter.id])
    expect(rule).to be_actionable(in_winter.default_variant.line_items.build(product: in_winter))
  end

  it 'matches no order while no collection is picked' do
    empty = described_class.create!(promotion: promotion, preferred_match_policy: 'all')
    expect(empty).not_to be_eligible(order_with(in_summer))
  end

  it 'needs a product from every collection with the all policy' do
    rule.update!(collection_ids: [summer.id, winter.id], preferred_match_policy: 'all')

    expect(described_class.find(rule.id)).not_to be_eligible(order_with(in_summer))
    expect(described_class.find(rule.id)).to be_eligible(order_with(in_summer, in_winter))
  end

  it 'discounts only collection members' do
    expect(rule.actionable?(line_item_for(in_summer))).to be(true)
    expect(rule.actionable?(line_item_for(in_winter))).to be(false)
  end

  context 'with the none policy' do
    before { rule.update!(preferred_match_policy: 'none') }

    let(:excluding) { described_class.find(rule.id) }
    let(:summer_line) { line_item_for(in_summer) }
    let(:winter_line) { line_item_for(in_winter) }

    it 'keeps the discount off collection members and on everything else' do
      expect(excluding.actionable?(summer_line)).to be(false)
      expect(excluding.excludes?(summer_line)).to be(true)
      expect(excluding.actionable?(winter_line)).to be(true)
      expect(excluding.excludes?(winter_line)).to be(false)
    end

    it 'is eligible unless every line is a collection member' do
      allow(order).to receive(:line_items).and_return([summer_line, winter_line])
      expect(excluding).to be_eligible(order)

      allow(order).to receive(:line_items).and_return([summer_line])
      expect(described_class.find(rule.id)).not_to be_eligible(order)
    end
  end

  it 'refuses a collection of another store' do
    foreign = Spree::Collection.create!(name: 'Collection 3', store: spree_stores(:other))

    expect { described_class.create!(promotion: promotion, collection_ids: [foreign.prefixed_id]) }.
      to raise_error(ActiveRecord::RecordNotFound)
  end
end
