require 'spec_helper'

RSpec.describe Spree::Return do
  use_record_fixtures

  let(:store) { @default_store }

  # One unit of the order's only line.
  def return_of(order, received_quantity: 0, **attributes)
    fulfillment_item = order.fulfillment_items.first

    Spree::Return.create!(
      order: order,
      store: order.store,
      stock_location: spree_stock_locations(:warehouse),
      return_line_items: [
        Spree::ReturnLineItem.new(
          fulfillment_item: fulfillment_item,
          line_item: fulfillment_item.line_item,
          variant: fulfillment_item.variant,
          quantity: 1,
          received_quantity: received_quantity
        )
      ],
      **attributes
    )
  end

  def received_return_of(order)
    return_of(order, status: 'received', approved_at: 1.day.ago, received_at: Time.current, received_quantity: 1)
  end

  it 'generates a prefixed number' do
    expect(return_of(spree_orders(:shipped)).number).to start_with('RET')
  end

  it 'requires at least one line item on create' do
    order = spree_orders(:shipped)
    record = described_class.new(
      store: store,
      order: order,
      stock_location: order.shipments.first.stock_location,
      status: described_class.default_status
    )

    expect(record).not_to be_valid
    expect(record.errors[:return_line_items]).to be_present
  end

  describe 'totals' do
    let(:return_record) { return_of(spree_orders(:shipped)) }

    it 'sums what the customer is owed from the line items' do
      expect(return_record.refund_total).to eq(return_record.return_line_items.sum(&:pre_tax_amount))
    end

    it 'tracks how much has actually been refunded' do
      expect(return_record.refunded_total).to eq(0)
      expect(return_record.refundable_total).to eq(return_record.refund_total)
    end

    it 'counts a refund the provider has not answered and not one that failed' do
      payment = return_record.order.payments.completed.first
      Spree::Refund.create!(
        transaction_id: 'refund-1',
        reason: Spree::RefundReason.create!(name: 'Goodwill 1'),
        status: 'requested',
        payment: payment,
        amount: 3,
        originator: return_record
      )
      Spree::Refund.create!(
        transaction_id: 'refund-2',
        reason: Spree::RefundReason.create!(name: 'Goodwill 2'),
        status: 'failed',
        failure_reason: 'Refused by the provider',
        payment: payment,
        amount: 5,
        originator: return_record
      )

      expect(return_record.reload.refunded_total).to eq(3)
      expect(described_class.includes(:refunds).find(return_record.id).refunded_total).to eq(3)
    end

    # V-3909: the customer is told about money once it has actually gone back.
    describe '#complete_refund!' do
      let(:payment) { return_record.order.payments.completed.first }

      before do
        allow(Spree::Events).to receive(:enabled?).and_return(true)
        allow(Spree::Events).to receive(:publish)
      end

      def completions
        have_received(:publish).with('return.refund_completed', anything, anything)
      end

      it 'completes a refund that went back at once, only once' do
        Spree::Refund.create!(
          transaction_id: 'refund-3',
          reason: Spree::RefundReason.create!(name: 'Goodwill 3'),
          status: 'completed',
          payment: payment,
          amount: 4,
          originator: return_record
        )
        Spree::Refund.create!(
          transaction_id: 'refund-4',
          reason: Spree::RefundReason.create!(name: 'Goodwill 4'),
          status: 'failed',
          failure_reason: 'Refused by the provider',
          payment: payment,
          amount: 5,
          originator: return_record
        )

        expect(return_record.complete_refund!(refund_finished: true)).to be(true)
        expect(return_record.complete_refund!(refund_finished: true)).to be(false)
        expect(return_record.complete_refund!).to be(false)

        expect(Spree::Events).to completions.once
        expect(return_record.completed_refunded_total).to eq(4)
      end

      it 'waits for the provider to answer a requested refund' do
        Spree::Refund.create!(
          transaction_id: 'refund-5',
          reason: Spree::RefundReason.create!(name: 'Goodwill 5'),
          status: 'completed',
          payment: payment,
          amount: 4,
          originator: return_record
        )
        requested = Spree::Refund.create!(
          transaction_id: 'refund-6',
          reason: Spree::RefundReason.create!(name: 'Goodwill 6'),
          status: 'requested',
          payment: payment,
          amount: 3,
          originator: return_record
        )

        expect(return_record.complete_refund!(refund_finished: true)).to be(false)
        expect(return_record.reload.refund_completion).to eq('awaiting')
        expect(return_record.completed_refunded_total).to eq(4)

        requested.update!(status: 'completed')

        expect(return_record.complete_refund!).to be(true)
        expect(Spree::Events).to completions.once
      end

      # A split-tender refund: the first payment's provider answers before the
      # workflow has refunded the second.
      it 'completes nothing from a webhook before the refund workflow has finished' do
        Spree::Refund.create!(
          transaction_id: 'refund-7',
          reason: Spree::RefundReason.create!(name: 'Goodwill 7'),
          status: 'completed',
          payment: payment,
          amount: 4,
          originator: return_record
        )

        expect(return_record.complete_refund!).to be(false)
        expect(return_record.reload.refund_completion).to be_nil
      end

      it 'completes nothing when the provider failed every refund' do
        requested = Spree::Refund.create!(
          transaction_id: 'refund-8',
          reason: Spree::RefundReason.create!(name: 'Goodwill 8'),
          status: 'requested',
          payment: payment,
          amount: 3,
          originator: return_record
        )
        return_record.complete_refund!(refund_finished: true)
        requested.update!(status: 'failed')

        expect(return_record.complete_refund!).to be(false)
        expect(Spree::Events).not_to completions
      end
    end

    # The refund dialog offers refundable_total, so a figure still counting
    # units that never arrived is money out of the door (V-3654).
    context 'when the warehouse counted fewer units than were announced' do
      let(:return_record) { received_return_of(spree_orders(:other_shipped)) }

      before do
        return_record.return_line_items.first.
          update!(quantity: 3, received_quantity: 2, pre_tax_amount: 269.97)
      end

      it 'owes only what arrived' do
        expect(return_record.refund_total).to eq(179.98)
        expect(return_record.refundable_total).to eq(179.98)
      end
    end

    # A third of a line does not divide, and this figure is the ceiling a
    # refund is checked against as well as the one the dialog offers.
    context 'when the share of the line does not divide evenly' do
      let(:return_record) { received_return_of(spree_orders(:other_shipped)) }
      let(:line) { return_record.return_line_items.first }

      it 'rounds what arrived to the currency' do
        line.update!(quantity: 3, received_quantity: 2, pre_tax_amount: 10.00)

        expect(return_record.refund_total).to eq(6.67)
      end

      it 'owes the whole line back when every unit arrived' do
        line.update!(quantity: 3, received_quantity: 3, pre_tax_amount: 29.99)

        expect(return_record.refund_total).to eq(29.99)
      end
    end

    # The 5.x migration task writes the status but no received_at, so an
    # upgraded store's received returns must not fall back to what the
    # customer announced (V-3654).
    context 'when a migrated return carries no received_at' do
      let(:return_record) { received_return_of(spree_orders(:other_shipped)) }

      before do
        return_record.return_line_items.first.
          update!(quantity: 3, received_quantity: 2, pre_tax_amount: 269.97)
        return_record.update_columns(received_at: nil)
      end

      it 'still owes only what arrived' do
        expect(return_record.reload.refund_total).to eq(179.98)
      end
    end
  end

  # The seller's clawback is built from these, so a line the warehouse never
  # counted must not appear: nothing came back, so nothing was earned back.
  describe '#refunded_line_amounts' do
    let(:return_record) { received_return_of(spree_orders(:shipped)) }
    let(:line) { return_record.return_line_items.first }

    it 'names each line and what it is worth' do
      expect(return_record.refunded_line_amounts).to eq(line.line_item_id => line.pre_tax_amount)
    end

    it 'counts what was received rather than what was announced' do
      line.update!(received_quantity: 0)

      expect(return_record.refunded_line_amounts).to be_empty
    end
  end

  describe Spree::ReturnLineItem do
    let(:return_record) { return_of(spree_orders(:shipped)) }
    let(:line) { return_record.return_line_items.first }

    context 'when the line was discounted' do
      let(:order) { spree_orders(:other_shipped) }
      let(:return_record) { return_of(order) }
      let(:line_item) { order.line_items.first }

      # Refunding the list price would give back more than the customer paid.
      it 'defaults the refundable amount to what the customer paid after the discount' do
        line_item.update_columns(price: 10, taxable_adjustment_total: -2)

        expect(line.pre_tax_amount).to eq(8)
      end

      it 'refunds nothing for a unit the customer got for free' do
        line_item.update_columns(price: 10, taxable_adjustment_total: -10)

        expect(line.pre_tax_amount).to eq(0)
      end
    end

    it 'requires a positive quantity' do
      line.quantity = 0

      expect(line).not_to be_valid
    end

    # Nothing has been counted yet, so what the customer announced is the only
    # measure of what the return will cost.
    it 'is owed the announced amount until the warehouse has counted' do
      expect(line.refund_amount).to eq(line.pre_tax_amount)
    end

    describe '#resellable_quantity' do
      before { line.update!(quantity: 3) }

      it 'counts the received units that went back on the shelf' do
        line.update!(received_quantity: 3, resellable_quantity: 2, resellable: false)

        expect([line.resellable_quantity, line.unresellable_quantity, line.unreceived_quantity]).to eq([2, 1, 0])
      end

      # Lines received before the count was stored carry only the flag.
      it 'reads a line received before the count was stored from its flag' do
        line.update_columns(received_quantity: 2, resellable_quantity: 0, resellable: true)
        expect([line.resellable_quantity, line.unreceived_quantity]).to eq([2, 1])

        line.update_columns(resellable: false)
        expect(line.resellable_quantity).to eq(0)
      end
    end
  end
  describe '#to_package' do
    let(:order) { spree_orders(:shipped) }
    let(:return_record) { return_of(order) }
    let(:fulfillment_item) { return_record.return_line_items.first.fulfillment_item }

    # The return is for one unit; the shipment carried three.
    before { fulfillment_item.update_columns(quantity: 3) }

    # A partial return ships back what the customer is returning. Rating the
    # whole shipment buys the wrong postage and declares the wrong goods.
    it 'weighs only the units coming back' do
      expect(return_record.reload.to_package.contents.sum(&:quantity)).to eq(1)
    end

    it 'never rewrites what the shipment recorded as sent' do
      expect { return_record.reload.to_package }.not_to change { fulfillment_item.reload.quantity }
    end
  end

  describe 'external references' do
    let(:other_store) { spree_stores(:other) }
    let(:record) { return_of(spree_orders(:shipped).tap { |order| order.update_columns(store_id: other_store.id) }) }

    it_behaves_like 'files external references under its store'
  end
end
