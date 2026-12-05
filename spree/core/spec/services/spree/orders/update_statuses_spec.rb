require 'spec_helper'

RSpec.describe Spree::Orders::UpdateStatuses do
  let(:store) { @default_store }

  describe 'payment status' do
    let(:order) { create(:completed_order_with_totals, store: store) }

    it 'rolls up an order whose only payment waits on its provider as authorized' do
      create(:payment, order: order, amount: order.total, status: 'requested')

      described_class.call(order: order)

      expect(order.reload.payment_status).to eq('authorized')
    end

    it 'counts no refund the provider has not completed' do
      payment = create(:payment, order: order, amount: order.total, status: 'completed')
      create(:refund, :requested, payment: payment, amount: 5)
      create(:refund, :failed, payment: payment, amount: 5)

      described_class.call(order: order)

      expect(order.reload.payment_status).to eq('paid')
    end

    it 'gives the same figures for rows written by a gateway that answers at once' do
      payment = create(:payment, order: order, amount: order.total, status: 'completed')
      create(:refund, payment: payment, amount: 5)

      described_class.call(order: order)

      expect(order.reload.payment_status).to eq('partially_refunded')
    end
  end

  describe 'a full refund' do
    let(:order) { create(:completed_order_with_totals, store: store) }
    let(:line_item) { order.line_items.first }
    let!(:link) { create(:digital_link, line_item: line_item, digital_asset: create(:digital_asset, variant: line_item.variant)) }
    let!(:payment) { create(:payment, order: order, amount: order.total, status: 'completed') }

    before do
      order.update_column(:payment_status, 'paid')
      allow(order).to receive(:publish_event).and_call_original
    end

    it 'revokes the downloads and publishes order.refunded' do
      create(:refund, payment: payment, amount: order.total)

      described_class.call(order: order)

      expect(order.reload.payment_status).to eq('refunded')
      expect(link.reload).to be_revoked
      expect(order).to have_received(:publish_event).with('order.refunded')
    end

    it 'does neither after a partial refund' do
      create(:refund, payment: payment, amount: 1)

      described_class.call(order: order)

      expect(link.reload).not_to be_revoked
      expect(order).not_to have_received(:publish_event).with('order.refunded')
    end

    it 'leaves a link restored afterwards alone when the order is recomputed' do
      create(:refund, payment: payment, amount: order.total)
      described_class.call(order: order)
      link.reload.restore!

      described_class.call(order: order.reload)

      expect(link.reload).not_to be_revoked
    end

    it 'is judged by the stored status, not a copy loaded before another call refunded the order' do
      create(:refund, payment: payment, amount: order.total)
      Spree::Order.where(id: order.id).update_all(payment_status: 'refunded')

      described_class.call(order: order)

      expect(link.reload).not_to be_revoked
      expect(order).not_to have_received(:publish_event).with('order.refunded')
    end

    it 'leaves the order unrefunded when the revoke fails, so the next recomputation retries' do
      create(:refund, payment: payment, amount: order.total)
      allow(Spree::DigitalLink).to receive(:revoke_all!).and_raise(ActiveRecord::StatementInvalid, 'boom')

      expect { described_class.call(order: order) }.to raise_error(ActiveRecord::StatementInvalid)
      expect(order.reload.payment_status).to eq('paid')

      allow(Spree::DigitalLink).to receive(:revoke_all!).and_call_original
      described_class.call(order: order)

      expect(link.reload).to be_revoked
    end
  end

  describe 'fulfillment status' do
    let(:order) { create(:order_ready_to_ship, line_items_count: 2, store: store) }

    # A recalled parcel's backordered items are no longer waited on: the order
    # is described by the parcels still going out.
    it 'ignores backordered items on a canceled fulfillment' do
      backordered = order.fulfillments.first
      live = create(:fulfillment, order: order, status: 'unfulfilled')
      order.line_items.last.fulfillment_items.update_all(fulfillment_id: live.id)
      backordered.fulfillment_items.update_all(status: 'backordered')
      backordered.update_columns(status: 'canceled')

      described_class.call(order: order)

      expect(order.reload.fulfillment_status).to eq('unfulfilled')
    end
  end

  # A split checkout's child reads its shares: a capture the provider has not
  # answered keeps its claim and leaves the share authorized.
  describe 'payment status of a split checkout child' do
    let(:group) { create(:order_group, store: store) }
    let!(:child) { create(:order, store: store, order_group: group, total: 40) }
    let(:payment) { create(:payment, order: nil, cart: nil, order_group: group, amount: 40, status: 'requested') }

    it 'rolls up a share waiting on its provider as authorized' do
      create(:payment_split, payment: payment, order: child, authorized_amount: 40, claimed_amount: 40)

      described_class.call(order: child)

      expect(child.reload.payment_status).to eq('authorized')
    end
  end
end
