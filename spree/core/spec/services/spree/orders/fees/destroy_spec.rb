require 'spec_helper'

module Spree
  RSpec.describe Orders::Fees::Destroy do
    use_record_fixtures

    let(:store) { @default_store }
    let(:order) { spree_orders(:placed) }
    let!(:fee) do
      Spree::Fee.create!(label: 'Handling fee', order: order, amount: 4, kind: 'surcharge').tap { order.recalculate_totals! }
    end

    describe '#call' do
      it 'destroys the row and re-sums the order totals' do
        expect do
          result = described_class.call(order: order, fee: fee)

          expect(result).to be_success
        end.to change { order.reload.total }.by(-4).and change { order.fees.count }.by(-1)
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
            described_class.call(order: order, fee: fee)
          end.to change { order.reload.payment_status }.from('paid').to('overcharged')
        end
      end
    end
  end
end
