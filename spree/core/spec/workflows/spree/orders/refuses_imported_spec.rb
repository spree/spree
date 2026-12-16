require 'spec_helper'

# What staff may and may not do to an order an import brought over.
RSpec.describe Spree::Orders::RefusesImported do
  # A fresh instance: the shared one memoizes a default stock location that
  # an earlier example may have rolled back.
  let(:store) { Spree::Store.find(@default_store.id) }
  let(:variant) { create(:variant, sku: 'IMPORTED-1') }
  let(:order) { create_imported_order(variant: variant, store: store) }
  let(:fulfillment_item) { order.fulfillment_items.first }

  def expect_refused(result)
    expect(result).to be_failure
    expect(result.error.code).to eq('order_imported')
  end

  it 'refuses a return' do
    expect_refused Spree.return_create_workflow.call(order: order, items: [{ fulfillment_item: fulfillment_item, quantity: 1 }])
  end

  it 'refuses an exchange' do
    items = [{ fulfillment_item: fulfillment_item, quantity: 1, new_variant: variant }]

    expect_refused Spree.exchange_create_workflow.call(order: order, items: items)
  end

  it 'refuses a claim' do
    expect_refused Spree.claim_create_workflow.call(order: order, items: [{ fulfillment_item: fulfillment_item, quantity: 1 }])
  end

  it 'refuses an invoice request' do
    expect_refused Spree.invoice_request_create_workflow.call(order: order)
  end

  it 'refuses to generate an invoice' do
    expect_refused Spree.invoice_generate_workflow.call(order: order, kind: 'invoice')
  end

  it 'refuses an order edit' do
    expect(Spree::OrderChanges::Begin.refusal_for(order)).to eq(:order_imported)
  end

  it 'refuses a manual discount, which is an order edit' do
    result = Spree.order_change_apply_service.call(
      order: order, actions: [{ kind: 'add_discount', label: 'Goodwill', value: 1, value_type: 'flat' }]
    )

    expect(result).to be_failure
    expect(result.error.value).to eq(:order_imported)
  end

  it 'refuses a fee' do
    expect_refused Spree.order_fee_create_service.call(order: order, attributes: { label: 'Rush', amount: 5 })
  end

  it 'leaves a return on an ordinary order alone' do
    ordinary = create(:shipped_order, store: store)

    expect(Spree::OrderChanges::Begin.refusal_for(ordinary)).not_to eq(:order_imported)
  end

  describe 'what stays allowed' do
    let(:stock_location) { store.default_stock_location }
    let!(:stock_level) do
      variant.stock_levels.find_or_create_by!(stock_location: stock_location).tap { |level| level.update_columns(count_on_hand: 5) }
    end

    it 'ships a pending fulfillment without moving stock' do
      order = create_imported_order(variant: variant, store: store, order: { fulfillment_status: 'unfulfilled' })

      result = Spree.fulfillment_fulfill_workflow.call(fulfillment: order.fulfillments.sole)

      expect(result).to be_success
      expect(stock_level.reload.count_on_hand).to eq(5)
      expect(order.reload.fulfillment_status).to eq('fulfilled')
    end

    it 'cancels an unfulfilled order, returning its units to stock without asking the tax provider' do
      order = create_imported_order(variant: variant, store: store, quantity: 2, order: { fulfillment_status: 'unfulfilled' })
      expect_any_instance_of(order.tax_provider.class).not_to receive(:void)

      result = Spree.order_cancel_workflow.call(order: order)

      expect(result).to be_success
      expect(order.reload).to be_canceled
      expect(stock_level.reload.count_on_hand).to eq(7)
    end

    it 'records a refund against an imported payment without reaching a provider' do
      expect_any_instance_of(Spree::PaymentMethod::Imported).not_to receive(:credit)

      result = Spree.refund_create_workflow.call(payment: order.payments.sole, amount: 4)

      expect(result).to be_success
      expect(result.value).to be_completed
    end
  end
end
