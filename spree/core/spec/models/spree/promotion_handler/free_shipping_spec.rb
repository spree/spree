require 'spec_helper'

module Spree
  module PromotionHandler
    describe FreeShipping, type: :model do
      use_record_fixtures

      subject { Spree::PromotionHandler::FreeShipping.new(order) }

      let(:order) { spree_orders(:empty_parcel) }
      let(:shipment) { spree_fulfillments(:empty_parcel) }

      let(:calculator) { Calculator::FlatPercentItemTotal.new(preferred_flat_percent: 10) }

      context 'activates in Shipment level' do
        let(:promotion) do
          Spree::Promotion.create!(
            code: 'CODE-1',
            starts_at: 1.hour.ago,
            name: 'Free Shipping',
            store: order.store,
            kind: :automatic
          )
        end
        let!(:action) { Promotion::Actions::FreeShipping.create(promotion: promotion) }

        it 'creates the adjustment' do
          expect { subject.activate }.to change { shipment.discounts.count }.by(1)
        end
      end

      context 'if promo has a code' do
        let(:promotion) do
          Spree::Promotion.create!(
            starts_at: 1.hour.ago,
            name: 'Free Shipping',
            store: order.store,
            code: 'code'
          )
        end
        let!(:action) { Spree::Promotion::Actions::FreeShipping.create(promotion: promotion) }

        it 'does adjust the shipment when applied to order' do
          order.promotions << promotion

          expect { subject.activate }.to change { shipment.discounts.count }
        end

        it 'does not adjust the shipment when not applied to order' do
          expect { subject.activate }.not_to change { shipment.discounts.count }
        end
      end

      context 'if promo has multiple codes' do
        let(:promotion) do
          Spree::Promotion.create!(
            code: 'CODE-3',
            starts_at: 1.hour.ago,
            name: 'Free Shipping',
            store: order.store,
            multi_codes: true,
            number_of_codes: 1
          )
        end
        let!(:action) { Spree::Promotion::Actions::FreeShipping.create(promotion: promotion) }

        it 'does adjust the shipment when applied to order' do
          promotion.coupon_codes.first.apply_order!(order)
          order.promotions << promotion

          expect { subject.activate }.to change { shipment.discounts.count }
        end

        it 'does not adjust the shipment when not applied to order' do
          expect { subject.activate }.not_to change { shipment.discounts.count }
        end

        it 'does not adjust the shipment when the order does not hold a code' do
          order.promotions << promotion

          expect { subject.activate }.not_to change { shipment.discounts.count }
        end
      end

      context 'if promo has a path' do
        let(:promotion) do
          Spree::Promotion.create!(
            code: 'CODE-4',
            starts_at: 1.hour.ago,
            name: 'Free Shipping',
            store: order.store,
            kind: :automatic,
            path: 'path'
          )
        end
        let!(:action) { Promotion::Actions::FreeShipping.create(promotion: promotion) }

        it 'does not adjust the shipment' do
          expect { subject.activate }.not_to change { shipment.discounts.count }
        end
      end
    end
  end
end
