require 'spec_helper'

RSpec.describe Spree::Promotion::Rules::Tag, type: :model do
  use_record_fixtures

  let(:store) { @default_store }
  let(:promotion) { Spree::Promotion.create!(name: 'Promo', code: 'CODE-1', starts_at: 1.hour.ago, store: store) }
  let(:rule) { described_class.create!(promotion: promotion, preferred_tags: ['outlet']) }
  let(:outlet) { spree_products(:shirt).tap { |product| product.update!(tag_list: ['outlet']) } }
  let(:sale) { spree_products(:cap).tap { |product| product.update!(tag_list: ['sale']) } }
  let(:untagged) { spree_products(:scarf) }
  let(:order) { spree_orders(:draft) }

  def order_with(*products)
    allow(order).to receive(:product_ids).and_return(products.map(&:id))
    order
  end

  def line_item_for(product)
    Spree::LineItem.new(variant: product.default_variant)
  end

  it 'is registered under the tag api type' do
    expect(Spree.promotions.rules).to include(described_class)
    expect(described_class.api_type).to eq('tag')
  end

  it 'cleans up the tag list on write' do
    rule.update!(preferred_tags: [' outlet ', 'Outlet', '', 'sale'])
    expect(rule.preferred_tags).to eq(%w[outlet sale])

    rule.update!(preferred_tags: 'outlet, clearance')
    expect(rule.preferred_tags).to eq(%w[outlet clearance])
  end

  it 'is eligible when the order has a product with any of the tags' do
    expect(rule).to be_eligible(order_with(outlet))
    expect(rule).not_to be_eligible(order_with(sale, untagged))
    expect(rule.eligibility_errors.full_messages).to include(I18n.t('spree.eligibility_errors.messages.no_matching_tags'))
  end

  it 'ignores product labels' do
    labelled = spree_products(:belt).tap { |product| product.update!(label_list: ['outlet']) }

    expect(rule).not_to be_eligible(order_with(labelled))
    expect(rule.actionable?(line_item_for(labelled))).to be(false)
  end

  it 'reports only the latest check on a reused instance' do
    expect(rule).not_to be_eligible(order_with(sale))
    expect(rule).to be_eligible(order_with(outlet))
    expect(rule.eligibility_errors).to be_empty
  end

  it 'matches tags whatever their letter case' do
    rule.update!(preferred_tags: ['OUTLET'])
    expect(described_class.find(rule.id)).to be_eligible(order_with(outlet))
  end

  it 'matches no order while no tag is picked' do
    empty = described_class.create!(promotion: promotion, preferred_match_policy: 'all')
    expect(empty).not_to be_eligible(order_with(outlet))
    expect(empty.actionable?(line_item_for(outlet))).to be(false)
  end

  it 'needs a product with every tag under the all policy' do
    rule.update!(preferred_tags: %w[outlet sale], preferred_match_policy: 'all')

    expect(described_class.find(rule.id)).not_to be_eligible(order_with(outlet))
    expect(described_class.find(rule.id)).to be_eligible(order_with(outlet, sale))
  end

  it 'discounts only tagged products' do
    expect(rule.actionable?(line_item_for(outlet))).to be(true)
    expect(rule.actionable?(line_item_for(sale))).to be(false)
    expect(rule.excludes?(line_item_for(outlet))).to be(false)
  end

  context 'with the none policy' do
    before { rule.update!(preferred_match_policy: 'none') }

    let(:excluding) { described_class.find(rule.id) }
    let(:outlet_line) { line_item_for(outlet) }
    let(:sale_line) { line_item_for(sale) }

    it 'keeps the discount off tagged products and on everything else' do
      expect(excluding.actionable?(outlet_line)).to be(false)
      expect(excluding.excludes?(outlet_line)).to be(true)
      expect(excluding.actionable?(sale_line)).to be(true)
      expect(excluding.excludes?(sale_line)).to be(false)
    end

    it 'is eligible unless every line is tagged' do
      allow(order).to receive(:line_items).and_return([outlet_line, sale_line])
      expect(excluding).to be_eligible(order)

      allow(order).to receive(:line_items).and_return([outlet_line])
      expect(described_class.find(rule.id)).not_to be_eligible(order)
    end
  end

  describe 'with a line item discount' do
    let(:order) { spree_orders(:draft_pair) }
    let(:promotion) { Spree::Promotion.create!(name: 'Promo', starts_at: 1.hour.ago, kind: :automatic, code: nil, store: store) }
    let(:tagged_line_item) { order.line_items.first }
    let(:action) do
      Spree::Promotion::Actions::CreateItemAdjustments.create!(
        promotion: promotion, calculator: Spree::Calculator::PercentOnLineItem.new(preferred_percent: 15)
      )
    end

    before do
      tagged_line_item.product.update!(tag_list: ['outlet'])
      described_class.create!(promotion: promotion, preferred_tags: ['outlet'])
      promotion.reload
    end

    it 'discounts only the tagged line items' do
      action.perform(order: order, promotion: promotion)

      discounts = order.discounts.reload
      expect(discounts.map(&:line_item_id)).to eq([tagged_line_item.id])
      expect(discounts.first.amount).to eq(-(tagged_line_item.amount * BigDecimal('0.15')).round(2))
    end
  end
end
