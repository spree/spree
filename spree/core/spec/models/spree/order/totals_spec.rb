require 'spec_helper'

module Spree
  describe Order, type: :model do
    use_record_fixtures

    let(:store) { @default_store }
    let(:order) { spree_orders(:empty) }
    let(:shirt) { spree_variants(:large_mug) }

    context 'adds item to cart and activates promo' do
      let(:promotion) { Spree::Promotion.create!(code: 'CODE-1', starts_at: 1.hour.ago, name: 'Huhu', kind: :automatic) }
      let(:calculator) { Calculator::FlatPercentItemTotal.new(preferred_flat_percent: 10) }
      let!(:action) { Promotion::Actions::CreateAdjustment.create(promotion: promotion, calculator: calculator) }

      before { Spree::Orders::AddItem.call(order: order, variant: shirt).value }

      context 'item quantity changes' do
        it 'recalculates order adjustments' do
          expect do
            Spree::Orders::AddItem.call(order: order, variant: shirt, quantity: 3)
          end.to change { order.discounts.pluck(:amount) }
        end
      end
    end
  end
end
