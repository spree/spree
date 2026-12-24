require 'spec_helper'

module Spree
  RSpec.describe Orders::Discounts::Destroy do
    use_record_fixtures

    let(:store) { @default_store }
    let(:order) { spree_orders(:placed) }
    let!(:discount) do
      Spree::Discount.create!(
        label: 'Discount',
        order: order,
        line_item: order.line_items.first,
        amount: -2,
        kind: 'manual'
      ).tap do
        order.recalculate_totals!
      end
    end

    describe '#call' do
      it 'destroys the row and re-sums the order totals' do
        expect do
          result = described_class.call(order: order, discount: discount)

          expect(result).to be_success
        end.to change { order.reload.total }.by(2).and change { order.discounts.count }.by(-1)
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

        it 'reads partially paid once the total rises above what was paid' do
          expect do
            described_class.call(order: order, discount: discount)
          end.to change { order.reload.payment_status }.from('paid').to('partially_paid')
        end
      end

      it 'refuses promotion-sourced rows' do
        discount.update_columns(kind: 'promotion')

        result = described_class.call(order: order, discount: discount)

        expect(result).to be_failure
        expect(result.error.value).to eq(:promotion_discount_not_editable)
        expect(Spree::Discount.exists?(discount.id)).to be(true)
      end
    end
  end
end
