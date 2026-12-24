require 'spec_helper'

module Spree
  RSpec.describe Orders::Discounts::Update do
    use_record_fixtures

    let(:store) { @default_store }
    let(:order) { spree_orders(:placed) }
    let(:discount) do
      Spree::Discount.create!(
        label: 'Discount',
        order: order,
        line_item: order.line_items.first,
        amount: -2,
        kind: 'manual'
      )
    end

    describe '#call' do
      it 'updates the row and re-sums the order totals' do
        expect do
          result = described_class.call(order: order, discount: discount, attributes: { amount: -5, label: 'Bigger' })

          expect(result).to be_success
          expect(discount.reload).to have_attributes(amount: -5, label: 'Bigger')
        end.to change { order.reload.total }.by(-5)
      end

      it 'refuses promotion-sourced rows' do
        discount.update_columns(kind: 'promotion')

        result = described_class.call(order: order, discount: discount, attributes: { label: 'Nope' })

        expect(result).to be_failure
        expect(result.error.value).to eq(:promotion_discount_not_editable)
      end

      it 'fails without touching totals when the update is invalid' do
        expect do
          result = described_class.call(order: order, discount: discount, attributes: { amount: 3 })

          expect(result).to be_failure
        end.not_to change { order.reload.total }
      end

      context 'when the order has been paid in full' do
        before do
          discount
          order.recalculate_totals!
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
            described_class.call(order: order, discount: discount, attributes: { amount: -5 })
          end.to change { order.reload.payment_status }.from('paid').to('overcharged')
        end
      end
    end
  end
end
