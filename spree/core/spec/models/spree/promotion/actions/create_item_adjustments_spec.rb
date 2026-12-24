require 'spec_helper'

describe Spree::Promotion::Actions::CreateItemAdjustments, type: :model do
  use_record_fixtures

  let(:order) { spree_orders(:draft_pair) }
  let(:promotion) do
    Spree::Promotion.create!(
      name: 'Promo',
      starts_at: 1.hour.ago,
      kind: :automatic,
      code: nil,
      store: order.store
    )
  end
  let(:action) do
    described_class.create!(promotion: promotion, calculator: Spree::Calculator::FlatRate.new(preferred_amount: 3))
  end

  describe '#perform' do
    it 'writes a discount per actionable line item and reports action taken' do
      expect(action.perform(order: order, promotion: promotion)).to be(true)

      rows = order.discounts.reload
      expect(rows.size).to eq(2)
      expect(rows.map(&:amount)).to all(eq(-3))
      expect(rows.map(&:promotion_action_id).uniq).to eq([action.id])
    end

    it 'is idempotent' do
      action.perform(order: order, promotion: promotion)
      action.perform(order: order, promotion: promotion)

      expect(order.discounts.reload.size).to eq(2)
    end

    context 'when a rule excludes one of the products' do
      let(:excluded_line_item) { order.line_items.first }

      before do
        Spree::Promotion::Rules::Product.create!(
          promotion: promotion,
          preferred_match_policy: 'none',
          product_ids_to_add: [excluded_line_item.product_id]
        )
        promotion.reload
      end

      it 'discounts only the other lines' do
        action.perform(order: order, promotion: promotion)

        expect(order.discounts.reload.map(&:line_item_id)).to eq([order.line_items.last.id])
      end
    end

    it 'skips a line whose product is not discountable' do
      order.line_items.first.product.update_column(:promotionable, false)

      action.perform(order: order, promotion: promotion)

      expect(order.discounts.reload.map(&:line_item_id)).to eq([order.line_items.last.id])
    end

    it 'reports no action when nothing is actionable' do
      allow(promotion).to receive(:line_item_actionable?).and_return(false)
      expect(action.perform(order: order, promotion: promotion)).to be(false)
      expect(order.discounts.reload).to be_empty
    end

    context 'when the promotable is a cart' do
      let(:cart) do
        spree_carts(:filled).tap do |cart|
          cart.line_items.create!(variant: spree_variants(:shirt), quantity: 1, price: 10)
          cart.recalculate_totals!
        end
      end

      it 'writes a discount per line item' do
        expect(action.perform(order: cart, promotion: promotion)).to be(true)
        expect(cart.discounts.reload.map(&:amount)).to eq([-3, -3])
      end

      it 'writes a discount per line item when the promotion has a usage limit' do
        promotion.update!(usage_limit: 1)

        expect(action.perform(order: cart, promotion: promotion)).to be(true)
        expect(cart.discounts.reload.map(&:amount)).to eq([-3, -3])
      end
    end
  end

  describe '#compute_amount' do
    it 'caps at the line item amount' do
      expensive = described_class.create!(promotion: promotion, calculator: Spree::Calculator::FlatRate.new(preferred_amount: 999))
      allow(promotion).to receive(:line_item_actionable?).and_return(true)

      line_item = order.line_items.first
      expect(expensive.compute_amount(line_item)).to eq(-line_item.amount)
    end

    it 'returns 0 for non-actionable line items' do
      allow(promotion).to receive(:line_item_actionable?).and_return(false)
      expect(action.compute_amount(order.line_items.first)).to eq(0)
    end
  end

  it 'has line_item discount scope' do
    expect(action.discount_scope).to eq(:line_item)
  end
end
