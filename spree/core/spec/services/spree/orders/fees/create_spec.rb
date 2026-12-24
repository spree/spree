require 'spec_helper'

module Spree
  RSpec.describe Orders::Fees::Create do
    use_record_fixtures

    let(:store) { @default_store }
    let(:order) { spree_orders(:placed) }

    describe '#call' do
      it 'creates a surcharge fee by default and re-sums the order totals' do
        expect do
          result = described_class.call(order: order, attributes: { label: 'Gift wrap', amount: 4 })

          expect(result).to be_success
          expect(result.value).to have_attributes(label: 'Gift wrap', amount: 4, kind: 'surcharge')
        end.to change { order.reload.total }.by(4).and change { order.fee_total }.by(4)
      end

      it 'keeps an explicit kind' do
        result = described_class.call(order: order, attributes: { label: 'Handling', amount: 2, kind: 'handling' })

        expect(result.value.kind).to eq('handling')
      end

      it 'fails without touching totals when the fee is invalid' do
        expect do
          result = described_class.call(order: order, attributes: { label: 'Bad', amount: -3 })

          expect(result).to be_failure
          expect(result.value.errors[:amount]).to be_present
        end.not_to change { [order.fees.count, order.reload.total] }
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

        it 'reads partially paid once the fee raises the total' do
          expect do
            described_class.call(order: order, attributes: { label: 'Freight', amount: 50 })
          end.to change { order.reload.payment_status }.from('paid').to('partially_paid')
        end
      end
    end
  end
end
