require 'spec_helper'

describe Spree::OrderPromotion, type: :model do
  use_record_fixtures

  subject { order.order_promotions.find_by(promotion: promotion) }

  let(:order) { spree_orders(:draft) }
  let(:promotion) { Spree::Promotion.create!(name: 'Promo', code: 'test', starts_at: 1.hour.ago) }

  before do
    Spree::Promotion::Actions::CreateItemAdjustments.create!(
      promotion: promotion,
      calculator: Spree::Calculator::FlatRate.new(preferred_amount: 10)
    )
    order.coupon_code = promotion.code
    Spree::PromotionHandler::Coupon.new(order).apply
    order.save!
    order.discounts.promotion.update_all(amount: -5.0)
  end

  context '#amount' do
    it 'equals sum of adjustments created by promotion' do
      expect(subject.amount).to eq(-5.0)
    end
  end

  context '#display_amount' do
    it 'returns Spree::Money instance with amount value and proper currency' do
      expect(subject.display_amount.to_s).to eq('-$5.00')
    end

    context 'different currency' do
      before { order.currency = 'EUR' }

      it 'return same currency as order' do
        expect(subject.currency).to eq('EUR')
        expect(subject.display_amount.currency).to eq('EUR')
      end
    end
  end
end
