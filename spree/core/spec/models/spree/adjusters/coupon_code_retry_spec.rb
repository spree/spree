require 'spec_helper'

# The persisted cart coupon code keeps its promotion in adjuster candidacy:
# the discount activates on the recalculation where the cart first qualifies
# and deactivates the same way (docs/plans review 2026-07-29).
describe 'coupon code retry on recalculation' do
  use_record_fixtures

  let(:store) { @default_store }
  let!(:promotion) do
    create_promotion(Spree::Promotion::Actions::CreateItemAdjustments, code: 'save5')
  end
  let(:cart) { spree_carts(:filled) }

  # Takes 5 off a cart of 30 or more.
  def create_promotion(action_class, **attributes)
    Spree::Promotion.create!(name: 'Promo', starts_at: 1.hour.ago, kind: :coupon_code, store: store, **attributes).tap do |promotion|
      Spree::Promotion::Rules::ItemTotal.create!(
        promotion: promotion,
        preferred_operator_min: 'gte',
        preferred_operator_max: 'lte',
        preferred_amount_min: 30,
        preferred_amount_max: 130
      )
      action_class.create!(promotion: promotion, calculator: Spree::Calculator::FlatRate.new(preferred_amount: 5))
    end
  end

  it 'activates the pending code once the cart qualifies and deactivates below threshold' do
    cart.update!(coupon_code: 'save5')
    cart.recalculate_totals!
    expect(cart.reload.discounts.where(promotion_id: promotion.id)).to be_empty

    # Grow the cart past the threshold — recalculation applies the code.
    Spree::LineItem.create!(quantity: 1, cart: cart, order: nil, price: 25, variant: spree_variants(:shirt))
    cart.line_items.reload
    cart.recalculate_totals!

    expect(cart.reload.discounts.where(promotion_id: promotion.id)).to be_present
    expect(cart.order_promotions.where(promotion_id: promotion.id)).to be_present

    # Shrink below the threshold — rows deactivate, the code stays.
    cart.line_items.order(:created_at).last.destroy!
    cart.line_items.reload
    cart.recalculate_totals!

    expect(cart.reload.discounts.where(promotion_id: promotion.id)).to be_empty
    expect(cart.read_attribute(:coupon_code)).to eq('save5')
  end

  it 'clears the persisted code when the promotion is removed' do
    cart.line_items.first.update!(price: 50)
    cart.update!(coupon_code: 'save5')
    cart.recalculate_totals!
    expect(cart.reload.discounts.where(promotion_id: promotion.id)).to be_present

    handler = Spree::PromotionHandler::Coupon.new(cart)
    handler.remove('save5')

    expect(handler.successful?).to be(true)
    expect(cart.reload.read_attribute(:coupon_code)).to be_nil
    expect(cart.discounts.where(promotion_id: promotion.id)).to be_empty
  end

  context 'with a batch of single-use codes' do
    let!(:promotion) do
      create_promotion(Spree::Promotion::Actions::CreateAdjustment, code: nil, multi_codes: true, number_of_codes: 2)
    end
    let(:coupon_code) { promotion.coupon_codes.first }
    let(:other_cart) { spree_carts(:other_filled) }

    def apply_code(owner)
      owner.update!(coupon_code: coupon_code.code)
      Spree::PromotionHandler::Coupon.new(owner).apply
    end

    def qualify(owner)
      Spree::LineItem.create!(variant: spree_variants(:shirt), quantity: 1, cart: owner, order: nil, price: 25)
      owner.line_items.reload
      owner.recalculate_totals!
    end

    it 'holds a code saved before the cart qualifies' do
      expect(apply_code(cart).status_code).to eq(:coupon_code_not_eligible)
      expect(coupon_code.reload.holder).to eq(cart)

      qualify(cart)

      expect(cart.reload.discount_total).to eq(-5)
    end

    it 'discounts only the cart that presented the code last' do
      apply_code(cart)
      apply_code(other_cart)

      qualify(cart)
      qualify(other_cart)

      expect(coupon_code.reload.holder).to eq(other_cart)
      expect(cart.reload.discount_total).to be_zero
      expect(other_cart.reload.discount_total).to eq(-5)
    end

    it 'never discounts a cart saving the code without holding it' do
      cart.update!(coupon_code: coupon_code.code)

      qualify(cart)

      expect(cart.reload.discount_total).to be_zero
    end

    it 'gives back a code saved before the cart qualified once another replaces it' do
      apply_code(cart)
      replacement = promotion.coupon_codes.second
      cart.update!(coupon_code: replacement.code)
      Spree::PromotionHandler::Coupon.new(cart).apply

      expect(coupon_code.reload.holder).to be_nil
      expect(replacement.reload.holder).to eq(cart)
    end

    it 'treats a saved code the cart does not hold as unavailable, whoever holds it' do
      apply_code(cart)

      expect(cart.coupon_code_unavailable?).to be(false)

      coupon_code.update!(cart: other_cart)

      expect(cart.coupon_code_unavailable?).to be(true)

      coupon_code.remove_from_order

      expect(cart.coupon_code_unavailable?).to be(true)
    end

    it 'lets the shopper remove a code saved before the cart qualified' do
      apply_code(cart)

      handler = Spree::PromotionHandler::Coupon.new(cart).remove(coupon_code.code)

      expect(handler.successful?).to be(true)
      expect(cart.reload.read_attribute(:coupon_code)).to be_nil
      expect(coupon_code.reload.holder).to be_nil
    end
  end
end
