require 'spec_helper'

module Spree
  module PromotionHandler
    describe Cart, type: :model do
      use_record_fixtures

      subject { Cart.new(order, line_item) }

      let(:line_item) { spree_line_items(:unpacked) }
      let(:order) { line_item.order }

      let(:promotion) do
        Spree::Promotion.create!(
          code: 'CODE-1',
          starts_at: 1.hour.ago,
          name: 'At line items',
          store: order.store,
          kind: :automatic
        )
      end
      let(:calculator) { Calculator::FlatPercentItemTotal.new(preferred_flat_percent: 10) }

      shared_context 'creates the adjustment' do
        it 'creates the adjustment' do
          expect do
            subject.activate
          end.to change { adjustable.discounts.count }.by(1)
        end
      end

      context 'with excluded_promotion_ids' do
        subject { Cart.new(order, line_item, excluded_promotion_ids: [promotion.id]) }

        let!(:action) { Promotion::Actions::CreateItemAdjustments.create(promotion: promotion, calculator: calculator) }
        let(:other_promotion) do
          Spree::Promotion.create!(
            code: 'CODE-2',
            starts_at: 1.hour.ago,
            name: 'Other',
            store: order.store,
            kind: :automatic
          )
        end

        before { Promotion::Actions::CreateItemAdjustments.create(promotion: other_promotion, calculator: calculator) }

        it 'leaves the excluded promotion alone and still activates the others' do
          expect { subject.activate }.to change { line_item.discounts.count }.by(1)
          expect(line_item.discounts.map { |d| d.promotion_action.promotion }).to contain_exactly(other_promotion)
        end
      end

      context 'activates in LineItem level' do
        let!(:action) { Promotion::Actions::CreateItemAdjustments.create(promotion: promotion, calculator: calculator) }
        let(:adjustable) { line_item }

        context 'promotion with no rules' do
          include_context 'creates the adjustment'
        end

        context 'promotion includes item involved' do
          let!(:rule) { Promotion::Rules::Product.create(products: [line_item.product], promotion: promotion) }

          include_context 'creates the adjustment'
        end

        context 'promotion has item total rule' do
          let!(:rule) { Promotion::Rules::ItemTotal.create(preferred_operator_min: 'gt', preferred_amount_min: 50, preferred_operator_max: 'lt', preferred_amount_max: 150, promotion: promotion) }

          before do
            # Makes the order eligible for this promotion
            order.item_total = 100
            order.save
          end

          include_context 'creates the adjustment'
        end
      end

      context 'activates in Order level' do
        let!(:action) { Promotion::Actions::CreateAdjustment.create(promotion: promotion, calculator: calculator) }
        let(:adjustable) { order }

        context 'promotion with no rules' do
          before do
            # Gives the calculator something to discount
            order.item_total = 10
            order.save
          end

          include_context 'creates the adjustment'
        end

        context 'promotion has item total rule' do
          let!(:rule) { Promotion::Rules::ItemTotal.create(preferred_operator_min: 'gt', preferred_amount_min: 50, preferred_operator_max: 'lt', preferred_amount_max: 150, promotion: promotion) }

          before do
            # Makes the order eligible for this promotion
            order.item_total = 100
            order.save
          end

          include_context 'creates the adjustment'
        end
      end

      context 'activates promotions associated with the order' do
        let(:promo) do
          Spree::Promotion.create!(name: 'Promo', code: 'promo', starts_at: 1.hour.ago).tap do |promo|
            Promotion::Actions::CreateItemAdjustments.create!(
              promotion: promo, calculator: Calculator::FlatRate.new(preferred_amount: 5)
            )
          end
        end
        let(:adjustable) { line_item }

        before do
          order.promotions << promo
        end

        it 'creates the adjustment' do
          expect do
            subject.activate
          end.to change { adjustable.discounts.count }.by(1)
        end
      end
    end
  end
end
