require 'spec_helper'

describe Spree::Adjusters::Promotion, type: :model do
  use_record_fixtures

  let(:order) { spree_orders(:draft_pair) }
  let(:store) { order.store }

  def line_promo(rate, code: nil)
    kind = code ? :coupon_code : :automatic
    promotion = Spree::Promotion.create!(name: 'Promo', starts_at: 1.hour.ago, kind: kind, code: code, store: store)
    Spree::Promotion::Actions::CreateItemAdjustments.create!(
      promotion: promotion,
      calculator: Spree::Calculator::FlatRate.new(preferred_amount: rate)
    )
    promotion
  end

  def order_promo(amount)
    promotion = Spree::Promotion.create!(name: 'Promo', starts_at: 1.hour.ago, kind: :automatic, code: nil, store: store)
    Spree::Promotion::Actions::CreateAdjustment.create!(
      promotion: promotion,
      calculator: Spree::Calculator::FlatRate.new(preferred_amount: amount)
    )
    promotion
  end

  it 'writes a discount row per line item for an applied promotion' do
    promo = line_promo(5)
    promo.activate(order: order)

    rows = order.discounts.reload
    expect(rows.size).to eq(2)
    expect(rows.map(&:amount)).to all(eq(-5))
    expect(rows.map(&:kind).uniq).to eq(['promotion'])
    expect(rows.map(&:promotion_id).uniq).to eq([promo.id])
  end

  it 'keeps only the winning promotion per line item' do
    weak = line_promo(2)
    strong = line_promo(7)
    weak.activate(order: order)
    strong.activate(order: order)
    described_class.adjust(order)

    rows = order.discounts.reload
    expect(rows.map(&:promotion_id).uniq).to eq([strong.id])
    expect(rows.map(&:amount)).to all(eq(-7))
  end

  it 'reinstates the losing promotion when the winner stops being eligible' do
    weak = line_promo(2)
    strong = line_promo(7)
    weak.activate(order: order)
    strong.activate(order: order)
    described_class.adjust(order)

    strong.update!(expires_at: 1.day.ago, starts_at: 2.days.ago)
    described_class.adjust(order)

    rows = order.discounts.reload
    expect(rows.map(&:promotion_id).uniq).to eq([weak.id])
    expect(rows.map(&:amount)).to all(eq(-2))
  end

  it 'removes rows whose promotion was deleted' do
    promo = line_promo(5)
    promo.activate(order: order)
    expect(order.discounts.reload.size).to eq(2)

    promo.promotion_actions.each { |action| action.update_column(:deleted_at, Time.current) }
    order.order_promotions.destroy_all
    described_class.adjust(order)

    expect(order.discounts.reload).to be_empty
  end

  it 'clamps so a line never goes below zero' do
    promo = Spree::Promotion.create!(name: 'Promo', starts_at: 1.hour.ago, kind: :automatic, code: nil, store: store)
    Spree::Promotion::Actions::CreateItemAdjustments.create!(
      promotion: promo,
      calculator: Spree::Calculator::FlatRate.new(preferred_amount: 999)
    )
    promo.activate(order: order)

    rows = order.discounts.reload
    expect(rows.size).to eq(2)
    rows.each do |row|
      expect(row.amount).to eq(-row.line_item.amount)
    end
  end

  describe 'order-level distribution' do
    let(:order) do
      spree_orders(:draft_pair).tap do |order|
        order.line_items.create!(variant: spree_variants(:shirt), quantity: 1, price: 10)
        order.recalculate_totals!
      end
    end

    it 'distributes the winner across line items with largest-remainder' do
      promo = order_promo(10)
      promo.activate(order: order)

      rows = order.discounts.reload
      expect(rows.size).to eq(3)
      expect(rows.sum(&:amount)).to eq(-10)
      expect(rows.map(&:line_item_id)).to match_array(order.line_items.ids)
    end

    it 'splits a remainder to the cent and sums exactly to the promotion amount' do
      promo = order_promo(10)
      promo.activate(order: order)

      amounts = order.discounts.reload.map(&:amount)
      expect(amounts).to match_array([BigDecimal('-3.34'), BigDecimal('-3.33'), BigDecimal('-3.33')])
      expect(amounts.sum).to eq(BigDecimal('-10'))
    end

    it 'splits a yen promotion in whole yen' do
      order.update_columns(currency: 'JPY')
      promo = order_promo(10)
      promo.promotion_actions.first.calculator.update!(preferred_currency: 'JPY')
      promo.activate(order: order)

      amounts = order.discounts.reload.map(&:amount)
      expect(amounts).to match_array([BigDecimal('-4'), BigDecimal('-3'), BigDecimal('-3')])
    end

    # A promotion that could only land on an already discounted line must
    # not beat one that discounts more.
    it 'compares candidates by what their lines have left' do
      discounted, *excluded = order.line_items.to_a
      excluded.each { |line_item| line_item.update_column(:price, 45) }
      discounted.update_column(:price, 10)
      Spree::Discount.create!(label: 'Discount', kind: 'manual', order: order, line_item: discounted, amount: -8)

      narrow = Spree::Promotion.create!(name: 'Promo', starts_at: 1.hour.ago, kind: :automatic, code: nil, store: store)
      Spree::Promotion::Actions::CreateAdjustment.create!(promotion: narrow, calculator: Spree::Calculator::FlatRate.new(preferred_amount: 10))
      Spree::Promotion::Rules::Product.create!(
        promotion: narrow,
        preferred_match_policy: 'none',
        product_ids_to_add: excluded.map(&:product_id)
      )
      wide = Spree::Promotion.create!(name: 'Promo', starts_at: 1.hour.ago, kind: :automatic, code: nil, store: store)
      Spree::Promotion::Actions::CreateAdjustment.create!(promotion: wide, calculator: Spree::Calculator::FlatRate.new(preferred_amount: 5))
      narrow.activate(order: order)
      wide.activate(order: order)
      described_class.adjust(order)

      rows = order.discounts.reload.select(&:promotion?)
      expect(rows.map(&:promotion_id).uniq).to eq([wide.id])
      expect(rows.sum(&:amount)).to eq(-5)
    end

    it 'never distributes more than the remaining line bases' do
      promo = order_promo(9_999)
      promo.activate(order: order)

      expect(order.discounts.reload.sum(&:amount)).to eq(-order.line_items.sum(&:amount))
    end
  end

  describe 'a line no promotion may touch' do
    let!(:gift_card_line) do
      product = Spree::Product.create!(
        name: 'Gift card',
        status: 'active',
        store: store,
        gift_card: true,
        delivery_profile: Spree::DeliveryProfiles::Digital.create!(name: 'Digital', store: store),
        prices: [{ currency: 'USD', amount: 50 }]
      )
      Spree::LineItem.create!(order: order, variant: product.default_variant, quantity: 1, price: 50)
    end

    it 'takes no line discount' do
      line_promo(5).activate(order: order)

      expect(order.discounts.reload.map(&:line_item_id)).not_to include(gift_card_line.id)
      expect(order.discounts.size).to eq(2)
    end

    it 'takes no share of an order discount' do
      promo = order_promo(10)
      promo.activate(order: order)

      rows = order.discounts.reload
      expect(rows.map(&:line_item_id)).not_to include(gift_card_line.id)
      expect(rows.sum(&:amount)).to eq(-10)
    end

    it 'does not count toward what a percentage takes off' do
      promo = Spree::Promotion.create!(name: 'Promo', starts_at: 1.hour.ago, code: nil, kind: :automatic, store: store)
      Spree::Promotion::Actions::CreateAdjustment.create!(
        promotion: promo, calculator: Spree::Calculator::FlatPercentItemTotal.new(preferred_flat_percent: 10)
      )
      promo.activate(order: order)

      others = order.line_items.reject(&:gift_card?).sum(&:amount)
      expect(order.discounts.reload.sum(&:amount)).to eq(-(others * 0.1).round(2))
    end
  end

  describe 'free shipping' do
    let(:order) { spree_orders(:draft) }

    it 'persists a fulfillment discount even at zero cost' do
      order.fulfillments.each { |fulfillment| fulfillment.update_column(:cost, 0) }
      promo = Spree::Promotion.create!(name: 'Free shipping', starts_at: 1.hour.ago, kind: :automatic, code: nil, store: store)
      Spree::Promotion::Actions::FreeShipping.create!(promotion: promo)
      promo.activate(order: order)

      rows = order.discounts.reload.select(&:fulfillment_id)
      expect(rows.size).to eq(order.fulfillments.count)
      expect(rows.map(&:amount)).to all(eq(0))
      expect(order.has_free_shipping?).to be(true)
    end
  end
end
