require 'spec_helper'

RSpec.describe Spree::OrderCancellationReason, type: :model do
  use_record_fixtures

  let(:store) { @default_store }

  describe '#can_be_deleted?' do
    let(:reason) { Spree::OrderCancellationReason.create!(name: 'Order Cancellation Reason 5', store: store) }

    it { expect(reason.can_be_deleted?).to be true }

    context 'when an order was canceled for this reason' do
      before { spree_orders(:empty).update!(cancel_reason: reason) }

      it { expect(reason.can_be_deleted?).to be false }

      it 'refuses the destroy rather than orphaning the order' do
        expect(reason.destroy).to be false
        expect(reason.errors[:base]).to be_present
      end
    end
  end
end
