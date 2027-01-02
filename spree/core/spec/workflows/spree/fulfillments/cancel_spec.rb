require 'spec_helper'

module Spree
  describe Fulfillments::Cancel do
    use_record_fixtures

    subject { described_class }

    let(:store) { @default_store }
    let(:order) { spree_orders(:ready_to_ship_pair) }
    let(:fulfillment) { order.fulfillments.first }

    let(:execute) { subject.call(fulfillment: fulfillment) }

    it 'cancels the fulfillment' do
      expect(execute.success?).to eq(true)
      expect(fulfillment.reload).to be_canceled
    end

    # The goods never left the shelf — placement only promised them — so
    # cancelling withdraws the promise and the physical count stays put.
    it 'withdraws the promise, on-hand and backordered units alike' do
      variant = fulfillment.fulfillment_items.first.variant
      quantity = fulfillment.fulfillment_items.where(variant_id: variant.id).sum(:quantity)
      stock_level = fulfillment.stock_location.stock_level(variant)
      fulfillment.stock_location.allocate(variant, quantity, fulfillment)
      count_on_hand_before = stock_level.reload.count_on_hand

      expect { execute }.to change { stock_level.reload.allocated_count }.by(-quantity)

      expect(stock_level.reload.count_on_hand).to eq(count_on_hand_before)
      expect(stock_level.stock_movements.released.last.fulfillment).to eq(fulfillment)
    end

    # A fulfillment created before typed movements holds no promise, so there
    # is nothing to withdraw — and withdrawing one it never made would take
    # units another order is waiting for.
    it 'withdraws nothing when the fulfillment holds no promise' do
      variant = fulfillment.fulfillment_items.first.variant
      stock_level = fulfillment.stock_location.stock_level(variant)
      stock_level.update_column(:allocated_count, 4)

      expect { execute }.not_to change { stock_level.reload.allocated_count }
    end

    # Fulfillment#provider builds a fresh Manual provider per call, so the
    # double is injected rather than stubbed on an instance.
    let(:provider) { instance_double(Spree::FulfillmentProvider::Manual, cancel_fulfillment: true) }

    it 'tells the provider to stand down' do
      allow(fulfillment).to receive(:provider).and_return(provider)
      expect(provider).to receive(:cancel_fulfillment).with(fulfillment)

      subject.call(fulfillment: fulfillment)
    end

    it 'refunds every active label first' do
      label = Spree::ShippingLabel.create!(
        owner: fulfillment,
        store: store,
        source: 'purchased',
        status: 'purchased',
        carrier: 'ups',
        tracking_number: '1Z879E930346830001',
        external_id: 'shp_1'
      )
      fulfillment.deliveries.create!(store: store, shipping_label: label, tracking_number: label.tracking_number, carrier: 'ups')
      allow(fulfillment).to receive(:provider).and_return(provider)
      allow(provider).to receive(:refund_label).with(label).and_return('refunded')

      subject.call(fulfillment: fulfillment)

      expect(label.reload).to be_refunded
      expect(provider).to have_received(:cancel_fulfillment)
    end

    it 'leaves the carrier alone when the caller batches provider calls' do
      allow(fulfillment).to receive(:provider).and_return(provider)
      expect(provider).not_to receive(:cancel_fulfillment)

      subject.call(fulfillment: fulfillment, notify_provider: false)
    end

    # The whole reason this moved out of the transition callback: a slow or
    # failing carrier must not hold the stock movements' row locks, and must
    # not roll back a release that already happened.
    it 'notifies the provider only after the restock has committed' do
      open_transactions = nil
      allow(fulfillment).to receive(:provider).and_return(provider)
      allow(provider).to receive(:cancel_fulfillment) do
        open_transactions = ApplicationRecord.connection.open_transactions
      end

      subject.call(fulfillment: fulfillment)

      # The suite wraps each example in a transaction, so "committed" here
      # means no transaction was opened beyond that outer one.
      expect(open_transactions).to eq(ApplicationRecord.connection.open_transactions)
    end

    it 'refuses a fulfillment that cannot cancel' do
      fulfillment.update!(status: 'fulfilled')

      result = subject.call(fulfillment: fulfillment)

      expect(result.success?).to eq(false)
      expect(result.error.to_s).to eq(I18n.t('spree.fulfillments.errors.cannot_cancel'))
      expect(fulfillment.reload).to be_fulfilled
    end

    describe 'hooks' do
      before { Spree.hooks.clear! }
      after { Spree.hooks.clear! }

      it 'lets a validate handler veto before anything is written' do
        Spree.hooks.register('fulfillments.cancel.validate') { |flow| flow.reject!('already picked') }

        result = execute

        expect(result.success?).to eq(false)
        expect(result.error.to_s).to eq('already picked')
        expect(fulfillment.reload).not_to be_canceled
      end

      it 'runs after_cancel with the canceled fulfillment' do
        seen = nil
        Spree.hooks.register('fulfillments.cancel.after_cancel') { |flow| seen = flow.fulfillment }

        execute

        expect(seen).to eq(fulfillment)
      end
    end
  end
end
