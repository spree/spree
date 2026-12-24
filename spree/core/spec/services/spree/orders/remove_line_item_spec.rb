require 'spec_helper'

module Spree
  describe Orders::RemoveLineItem do
    use_record_fixtures

    let(:order) { spree_orders(:draft) }
    let(:line_item) { order.line_items.first }

    it 'removes the line item from the order' do
      expect {
        described_class.call(order: order, line_item: line_item)
      }.to change { order.reload.line_items.count }.by(-1)
    end

    it 'recalculates the order totals from the lines that are left' do
      order = spree_orders(:empty)
      kept = Spree::LineItem.create!(order: order, quantity: 2, price: 24.50, variant: spree_variants(:shirt))
      removed = Spree::LineItem.create!(order: order, quantity: 1, price: 18.00, variant: spree_variants(:cap))
      Spree::Orders::Recalculate.call(order: order)
      expect(order.reload.item_total).to eq(67.0)

      described_class.call(order: order, line_item: removed)

      order.reload
      expect(order.line_items).to contain_exactly(kept)
      expect(order.item_total).to eq(49.0)
      expect(order.total).to eq(49.0)
      expect(order.total_quantity).to eq(2)
    end

    # Draft-order edits apply whole or fail; only carts get the cart
    # workflow's warn-and-skip contract, so this must not route there.
    it 'uses the order workflow, not the cart one' do
      expect(Spree::Orders::UpsertItems).to receive(:new).and_call_original
      expect(Spree::Carts::UpsertItems).not_to receive(:new)

      described_class.call(order: order, line_item: line_item)
    end

    it 'fails outright when a handler vetoes the removal' do
      Spree.hooks.register('orders.upsert_items.validate') { |flow| flow.reject!('locked') }

      result = nil
      expect {
        result = described_class.call(order: order, line_item: line_item)
      }.not_to change { order.reload.line_items.count }

      expect(result).to be_failure
    ensure
      Spree.hooks.clear!
    end

    describe 'a handler rejecting the removal after it is applied' do
      before { Spree.hooks.register('orders.upsert_items.after_items_upserted') { |flow| flow.reject!('locked') } }
      after { Spree.hooks.clear! }

      it 'keeps the line' do
        result = nil
        expect {
          result = described_class.call(order: order, line_item: line_item)
        }.not_to change { order.reload.line_items.count }

        expect(result).to be_failure
      end

      # The API calls this under the order's row lock, an open transaction.
      it 'keeps the line inside a caller transaction' do
        expect {
          order.with_lock { described_class.call(order: order, line_item: line_item) }
        }.not_to change { order.reload.line_items.count }
      end
    end
  end
end
