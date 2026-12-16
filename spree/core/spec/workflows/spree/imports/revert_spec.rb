require 'spec_helper'

RSpec.describe Spree::Imports::Revert do
  let(:store) { @default_store }
  let(:import) { create(:orders_import, store: store, status: :completed, preferred_inline: true) }
  let(:variant) { create(:variant, sku: 'REVERT-1') }

  def order_from_import(**args)
    order = create_imported_order(variant: variant, store: store, import: import, **args)
    create(:import_row, import: import, row_number: import.rows.count + 1, status: :completed, item: order, data: '{}')
    order
  end

  it 'deletes the orders the import wrote and moves it to reverted' do
    order = order_from_import

    result = described_class.call(import: import)

    expect(result).to be_success
    expect(Spree::Order.exists?(order.id)).to be(false)
    expect(import.reload.status).to eq('reverted')
    expect(import.preferred_revert_kept).to eq([])
    expect(import.can_be_deleted?).to be(true)
  end

  it 'keeps an order staff changed since, and reports it' do
    kept = order_from_import(order: { fulfillment_status: 'unfulfilled' })
    removed = order_from_import
    Spree.fulfillment_fulfill_workflow.call(fulfillment: kept.fulfillments.sole)

    described_class.call(import: import)

    expect(Spree::Order.exists?(removed.id)).to be(false)
    expect(kept.reload.import).to eq(import)
    expect(import.reload.preferred_revert_kept).to eq([{ 'item_type' => 'order', 'item_id' => kept.prefixed_id, 'reason' => 'changed' }])
    expect(import.can_be_deleted?).to be(false)
  end

  it 'deletes a placeholder product no remaining order uses' do
    placeholder_order = create_imported_order(
      variant: build(:variant, sku: 'LONG-GONE'), store: store, import: import
    )
    create(:import_row, import: import, row_number: 1, status: :completed, item: placeholder_order, data: '{}')
    product = placeholder_order.line_items.sole.product

    described_class.call(import: import)

    expect(Spree::Product.find_by(id: product.id)).to be_nil
  end

  it 'publishes nothing for the deleted orders' do
    order_from_import
    expect(Spree::Events).not_to receive(:publish).with(/\Aorder\./, any_args)

    described_class.call(import: import)
  end

  it 'refuses an import that is not completed' do
    import.update_columns(status: 'processing')

    expect(described_class.call(import: import)).to be_failure
  end

  it 'refuses a type that cannot be reverted' do
    products_import = create(:product_import, store: store, status: :completed)

    expect(described_class.call(import: products_import)).to be_failure
  end
end
