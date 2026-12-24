require 'spec_helper'

describe Spree::Promotions::DetachFromOwner do
  use_record_fixtures

  let(:store) { @default_store }
  let(:promotion) do
    Spree::Promotion.create!(name: 'Save 10', code: 'save10', starts_at: 1.hour.ago, store: store).tap do |promotion|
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

  it 'removes the order promotion and discounts and recalculates the cart' do
    result = described_class.call(owner: cart, promotion: promotion, clear_coupon_code: true)

    expect(result).to be_success
    cart.reload
    expect(cart.order_promotions).to be_empty
    expect(cart.discounts.promotion).to be_empty
    expect(cart.discount_total).to be_zero
    expect(cart.coupon_code).to be_nil
  end

  it 'keeps the entered code on the cart by default' do
    described_class.call(owner: cart, promotion: promotion)

    expect(cart.reload.coupon_code).to eq('save10')
  end

  it 'keeps the promotion itself' do
    described_class.call(owner: cart, promotion: promotion)

    expect(Spree::Promotion.exists?(promotion.id)).to be(true)
  end

  context 'when the owner is a completed order' do
    let(:order) { spree_orders(:placed) }

    before { Spree::OrderPromotion.create!(order: order, promotion: promotion) }

    it 'fails and leaves the order alone' do
      result = described_class.call(owner: order, promotion: promotion)

      expect(result).to be_failure
      expect(order.reload.order_promotions.count).to eq(1)
    end
  end
end
