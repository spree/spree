require 'spec_helper'

describe Spree::Promotion, type: :model do
  use_record_fixtures

  describe 'destroying a promotion that an open cart is using' do
    let(:store) { @default_store }
    let(:promotion) do
      Spree::Promotion.create!(name: 'Promo', code: 'save10', starts_at: 1.hour.ago, store: store).tap do |promotion|
        Spree::Promotion::Actions::CreateAdjustment.create!(
          promotion: promotion, calculator: Spree::Calculator::FlatRate.new(preferred_amount: 10)
        )
      end
    end
    let(:cart) { spree_carts(:filled) }

    before do
      cart.coupon_code = promotion.code
      Spree::PromotionHandler::Coupon.new(cart).apply
      cart.reload
    end

    it 'applies the code to the cart' do
      expect(cart.promotions).to contain_exactly(promotion)
      expect(cart.discount_total).to be_negative
    end

    it 'is allowed, because no placed order uses the promotion' do
      expect(promotion.destroy).to be_truthy
    end

    it 'leaves the cart readable' do
      promotion.destroy

      expect { cart.reload.order_promotions.map(&:name) }.not_to raise_error
    end

    it 'removes the promotion and its discount from the cart' do
      promotion.destroy
      cart.reload

      expect(cart.order_promotions).to be_empty
      expect(cart.discount_total).to be_zero
    end

    it 'is still blocked, and leaves the cart alone, when a placed order uses the promotion' do
      order = spree_orders(:placed)
      Spree::OrderPromotion.create!(order: order, promotion: promotion)

      expect(promotion.destroy).to be_falsey
      expect(cart.reload.order_promotions.count).to eq(1)
      expect(cart.discount_total).to be_negative
    end
  end

  describe 'destroying an automatic promotion that added a gift to an open cart' do
    let(:store) { @default_store }
    let(:gift) { spree_variants(:large_mug) }
    let(:promotion) { Spree::Promotion.create!(name: 'Promo', starts_at: 1.hour.ago, kind: :automatic, code: nil, store: store) }
    let(:cart) { spree_carts(:filled) }

    before do
      action = Spree::Promotion::Actions::CreateLineItems.create!(promotion: promotion)
      action.promotion_action_line_items.create!(variant: gift, quantity: 1)
      Spree.cart_recalculate_workflow.call(cart: cart)
      cart.reload
    end

    it 'starts with the gift in the cart' do
      expect(cart.line_items.map(&:variant)).to include(gift)
    end

    it 'removes the gift and does not add it back' do
      promotion.destroy
      cart.reload

      expect(cart.line_items.map(&:variant)).not_to include(gift)
      expect(cart.order_promotions).to be_empty
      expect(cart.item_total).to eq(cart.line_items.sum(&:amount))
    end
  end
end
