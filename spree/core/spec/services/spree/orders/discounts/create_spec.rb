require 'spec_helper'

module Spree
  RSpec.describe Orders::Discounts::Create do
    use_record_fixtures

    let(:store) { @default_store }
    let(:order) { spree_orders(:placed_pair) }
    let(:line_item) { order.line_items.first }

    describe '#call' do
      context 'targeting a line item' do
        it 'creates a flat manual discount row and re-sums the order totals' do
          expect do
            result = described_class.call(order: order, label: 'Appeasement', value: 3, line_item: line_item)

            expect(result).to be_success
            expect(result.value.sole).to have_attributes(
              line_item: line_item, label: 'Appeasement', amount: -3, kind: 'manual',
              value: 3, value_type: 'flat'
            )
          end.to change { order.reload.total }.by(-3).and change { order.adjustment_total }.by(-3)
        end

        it 'refuses a gift card line, whose cards are issued at face value' do
          line_item.variant.product.update_column(:gift_card, true)

          result = described_class.call(order: order, label: 'Appeasement', value: 3, line_item: line_item.reload)

          expect(result).to be_failure
          expect(line_item.discounts.reload).to be_empty
        end

        it 'computes a percent discount from the line item amount' do
          result = described_class.call(order: order, label: 'Ten off', value: 10, value_type: 'percent', line_item: line_item)

          expect(result.value.sole.amount).to eq(-1)
        end

        it 'clamps the amount so the line item never goes below zero' do
          Spree::Discount.create!(label: 'Discount', order: order, line_item: line_item, amount: -8, kind: 'manual')

          result = described_class.call(order: order, label: 'Big', value: 50, line_item: line_item)

          expect(result.value.sole.amount).to eq(-2)
        end

        it 'fails without creating a row when the line item is already fully discounted' do
          Spree::Discount.create!(label: 'Discount', order: order, line_item: line_item, amount: -10, kind: 'manual')

          expect do
            result = described_class.call(order: order, label: 'Nothing left', value: 5, line_item: line_item)

            expect(result).to be_failure
            expect(result.error.to_s).to eq(I18n.t('spree.errors.messages.discount_has_no_effect'))
          end.not_to change { order.discounts.count }
        end
      end

      context 'order-level (no line item)' do
        it 'distributes the amount across line items proportionally to their discountable bases' do
          expect do
            result = described_class.call(order: order, label: 'Order-wide', value: 10)

            expect(result).to be_success
            expect(result.value.map(&:line_item)).to match_array(order.line_items)
            expect(result.value.sum(&:amount)).to eq(-10)
          end.to change { order.reload.total }.by(-10)
        end

        it 'gives a gift card line no share' do
          line_item.variant.product.update_column(:gift_card, true)

          result = described_class.call(order: order, label: 'Order-wide', value: 10)

          expect(result.value.map(&:line_item)).to eq([order.line_items.second])
          expect(result.value.sum(&:amount)).to eq(-10)
        end

        it 'caps the distributed amount at the sum of the discountable bases' do
          result = described_class.call(order: order, label: 'Everything', value: 999)

          expect(result.value.sum(&:amount)).to eq(-20)
          expect(order.reload.total).to eq(order.delivery_total + order.additional_tax_total)
        end

        it 'skips line items with no remaining discountable base' do
          Spree::Discount.create!(label: 'Discount', order: order, line_item: line_item, amount: -10, kind: 'manual')

          result = described_class.call(order: order, label: 'Rest', value: 4)

          expect(result.value.sole.line_item).to eq(order.line_items.second)
        end
      end

      context 'with invalid input' do
        it 'fails on a non-positive value' do
          result = described_class.call(order: order, label: 'Zero', value: 0)

          expect(result).to be_failure
          expect(result.error.to_s).to eq(I18n.t('spree.errors.messages.discount_value_must_be_positive'))
        end

        it 'fails on an unknown value_type' do
          result = described_class.call(order: order, label: 'Odd', value: 5, value_type: 'points')

          expect(result).to be_failure
          expect(result.error.to_s).to eq(I18n.t('spree.errors.messages.discount_value_type_invalid'))
        end
      end

      context 'when the order has been paid in full' do
        before do
          Spree::Payment.create!(
            payment_method: spree_payment_methods(:credit_card),
            source: spree_credit_cards(:ready_to_ship),
            response_code: 'BGS-1',
            amount: order.total,
            order: order,
            status: 'completed'
          )
          order.update_statuses!
        end

        it 'reads overcharged once the total falls below what was paid' do
          expect do
            described_class.call(order: order, label: 'Goodwill', value: 3, line_item: line_item)
          end.to change { order.reload.payment_status }.from('paid').to('overcharged')
        end
      end
    end
  end
end
