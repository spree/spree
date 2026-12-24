require 'spec_helper'

describe Spree::StockReceipt, type: :model do
  use_record_fixtures

  let(:store) { @default_store }
  let(:purchase_order) do
    purchase_order = Spree::PurchaseOrder.create!(
      supplier: Spree::Supplier.create!(name: 'Acme Wholesale'),
      destination_location: spree_stock_locations(:shop),
      items: [Spree::PurchaseOrderItem.new(variant: spree_variants(:shirt), quantity_ordered: 10, unit_cost: 12.5)]
    )
    Spree::PurchaseOrders::MarkOrdered.call(purchase_order: purchase_order)
    purchase_order.reload
  end

  def build_receipt(**counts)
    described_class.new(
      receivable: purchase_order,
      received_at: Time.current,
      items: [Spree::StockReceiptItem.new(line: purchase_order.items.sole, quantity_accepted: 10, **counts)]
    )
  end

  describe 'a delivery' do
    it 'is numbered, dated and owned by its document\'s store' do
      receipt = build_receipt.tap(&:save!)

      expect(receipt.number).to start_with('SR')
      expect(receipt.store).to eq(store)
      expect(receipt.received_at).to be_present
      expect(receipt.items.sole).to have_attributes(line: purchase_order.items.sole, quantity_accepted: 10)
    end

    it 'has to bring something' do
      receipt = build_receipt
      receipt.items.clear

      expect(receipt).to be_invalid
      expect(receipt.errors[:items]).to be_present
    end

    it 'totals what it accepted and what it refused' do
      receipt = build_receipt(quantity_accepted: 7, quantity_rejected: 3, rejection_reason: 'damaged')

      expect(receipt.quantity_accepted_total).to eq(7)
      expect(receipt.quantity_rejected_total).to eq(3)
    end

    it 'is found from the document it was booked against' do
      receipt = build_receipt.tap(&:save!)

      expect(purchase_order.reload.stock_receipts).to eq([receipt])
    end
  end

  describe 'a line on it' do
    let(:line) { purchase_order.items.sole }
    let(:receipt) { build_receipt.tap(&:save!) }

    it 'counts accepted and rejected units together' do
      item = receipt.items.build(line: line, quantity_accepted: 4, quantity_rejected: 1, rejection_reason: 'wrong_item')

      expect(item).to be_valid
      expect(item.quantity_counted).to eq(5)
      expect(item.variant).to eq(line.variant)
    end

    it 'must count something' do
      item = receipt.items.build(line: line, quantity_accepted: 0)

      expect(item).to be_invalid
      expect(item.errors[:base]).to include(I18n.t('spree.stock_receipt.errors.nothing_counted'))
    end

    it 'needs a known reason for whatever it refused' do
      item = receipt.items.build(line: line, quantity_accepted: 4, quantity_rejected: 1)

      expect(item).to be_invalid
      expect(item.errors[:rejection_reason]).to be_present

      item.rejection_reason = 'crushed'
      expect(item).to be_invalid

      item.rejection_reason = 'damaged'
      expect(item).to be_valid
    end

    it 'refuses a negative count' do
      item = receipt.items.build(line: line, quantity_accepted: -1)

      expect(item).to be_invalid
    end
  end
end
