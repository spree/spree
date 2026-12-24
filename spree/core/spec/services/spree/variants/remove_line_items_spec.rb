require 'spec_helper'

module Spree
  describe Variants::RemoveLineItems do
    use_record_fixtures

    subject { described_class }

    describe '#call' do
      let(:variant) { spree_variants(:large_mug) }

      context 'when all order states allows to remove line items' do
        let!(:orders) { spree_orders(:draft, :other_draft, :unpacked) }

        before do
          orders.each { |order| order.line_items.take.update(variant: variant) }
        end

        it 'schedules a Spree::LineItems::RemoveFromOrderJob for each order' do
          expect(Spree::Variants::RemoveLineItemJob).to receive(:perform_later).with(line_item: orders.first.line_items.take).once
          expect(Spree::Variants::RemoveLineItemJob).to receive(:perform_later).with(line_item: orders.second.line_items.take).once
          expect(Spree::Variants::RemoveLineItemJob).to receive(:perform_later).with(line_item: orders.third.line_items.take).once

          subject.call(variant: variant)
        end
      end

      context 'when none of order states allow to remove line items' do
        let!(:orders) { spree_orders(:placed, :other_placed, :third_placed) }

        before do
          orders.each { |order| order.line_items.take.update(variant: variant) }
        end

        it 'does not schedule a Spree::LineItems::RemoveFromOrderJob for each order' do
          expect(Spree::Variants::RemoveLineItemJob).not_to receive(:perform_later)
        end
      end

      context 'when some of order states allow to remove line items' do
        let!(:pending_orders) { spree_orders(:draft, :other_draft, :unpacked) }
        let!(:cancelled_orders) do
          spree_orders(:placed, :other_placed, :third_placed).
            each { |order| order.update_columns(status: 'canceled', canceled_at: Time.current) }
        end

        before do
          pending_orders.each { |order| order.line_items.take.update(variant: variant) }
          cancelled_orders.each { |order| order.line_items.take.update(variant: variant) }
        end

        it 'schedules a Spree::LineItems::RemoveFromOrderJob for each pending order' do
          expect(Spree::Variants::RemoveLineItemJob).to receive(:perform_later).with(line_item: pending_orders.first.line_items.take).once
          expect(Spree::Variants::RemoveLineItemJob).to receive(:perform_later).with(line_item: pending_orders.second.line_items.take).once
          expect(Spree::Variants::RemoveLineItemJob).to receive(:perform_later).with(line_item: pending_orders.third.line_items.take).once

          subject.call(variant: variant)
        end

        it 'does not schedule a Spree::LineItems::RemoveFromOrderJob for each cancelled order' do
          expect(Spree::Variants::RemoveLineItemJob).not_to receive(:perform_later).with(line_item: cancelled_orders.first.line_items.take)
          expect(Spree::Variants::RemoveLineItemJob).not_to receive(:perform_later).with(line_item: cancelled_orders.second.line_items.take)
          expect(Spree::Variants::RemoveLineItemJob).not_to receive(:perform_later).with(line_item: cancelled_orders.third.line_items.take)

          subject.call(variant: variant)
        end
      end
    end
  end
end
