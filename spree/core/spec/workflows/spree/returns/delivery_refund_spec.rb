require 'spec_helper'

# A consumer who withdraws from a distance sale is owed what they paid for
# delivery as well as for the goods (Directive 2011/83/EU, Article 13).
RSpec.describe 'Refunding delivery with a return' do
  let(:store) { @default_store }
  let(:order) { create(:shipped_order, store: store, line_items_count: 1, line_items_price: 25) }
  let(:line_item) { order.line_items.first }
  let(:fulfillment) { order.fulfillments.first }
  let(:fulfillment_items) { order.fulfillment_items.to_a }

  before do
    Spree.hooks.clear!
    line_item.update_columns(quantity: 2)
    fulfillment_items.first.update_columns(quantity: 2)
    # Express delivery at 12, tax included as 2 of tax on top of 10.
    fulfillment.update_columns(cost: 10, adjustment_total: 2, additional_tax_total: 2)
    fulfillment.delivery_rates.delete_all
    create(:delivery_rate, fulfillment: fulfillment, cost: 10, selected: true)
    create(:delivery_rate, fulfillment: fulfillment, cost: 4, selected: false)
    create(:delivery_rate, fulfillment: fulfillment, cost: 0, selected: false,
                           delivery_method: create(:pickup_delivery_method, store: store))
    create(:tax_line, order: order, line_item: nil, fulfillment: fulfillment, amount: 2, rate: 0.2, label: 'VAT 20%')
    order.payments.completed.first.update_column(:amount, 500)
    allow_any_instance_of(Spree::Refund).to receive(:perform!).and_return(true)
  end

  after { Spree.hooks.clear! }

  def received_return(quantity: 2)
    return_record = Spree::Returns::Create.call(
      order: order, items: [{ fulfillment_item: fulfillment_items.first, quantity: quantity }]
    ).value
    Spree::Returns::Approve.call(return_record: return_record)
    Spree::Returns::Receive.call(return_record: return_record)
    return_record.reload
  end

  describe 'what the return offers' do
    it 'suggests the cheapest standard delivery once the whole order has come back' do
      return_record = received_return

      expect(return_record.suggested_delivery_refund).to eq(4)
      expect(return_record.delivery_refundable_total).to eq(12)
    end

    it 'suggests nothing for a partial return' do
      return_record = received_return(quantity: 1)

      expect(return_record.suggested_delivery_refund).to eq(0)
      expect(return_record.delivery_refundable_total).to eq(12)
    end

    it 'suggests what the customer paid when no rate was kept' do
      fulfillment.delivery_rates.delete_all

      expect(received_return.suggested_delivery_refund).to eq(12)
    end

    it 'counts units sent back across several returns' do
      first = received_return(quantity: 1)
      Spree::Returns::Refund.call(return_record: first)

      expect(received_return(quantity: 1).suggested_delivery_refund).to eq(4)
    end
  end

  describe 'refunding it' do
    it 'adds the delivery to the refund and gives back its tax' do
      return_record = received_return
      items = return_record.refund_total

      result = Spree::Returns::Refund.call(return_record: return_record, delivery_amount: 12)

      expect(result).to be_success, result.error.to_s
      expect(return_record.reload.delivery_lines.sole).to have_attributes(fulfillment: fulfillment, amount: 12)
      expect(return_record.delivery_refund_total).to eq(12)
      expect(return_record.refund_total).to eq(items + 12)
      expect(return_record.refunds.sole.amount).to eq(items + 12)
      expect(return_record.delivery_lines.sole.tax_lines.credits.sole).to have_attributes(
        amount: 2, original_tax_line: fulfillment.tax_lines.sole
      )
    end

    it 'gives back the delivery tax in proportion when less than the delivery is refunded' do
      return_record = received_return

      Spree::Returns::Refund.call(return_record: return_record, delivery_amount: 6)

      expect(return_record.reload.delivery_lines.sole.credited_tax_total).to eq(1)
    end

    it 'refunds no delivery unless asked' do
      return_record = received_return
      items = return_record.refund_total

      Spree::Returns::Refund.call(return_record: return_record)

      expect(return_record.reload.delivery_lines).to be_empty
      expect(return_record.refunds.sole.amount).to eq(items)
    end

    it 'refuses more than the delivery charged' do
      result = Spree::Returns::Refund.call(return_record: received_return, delivery_amount: 12.01)

      expect(result).to be_failure
      expect(result.error.value).to eq(:delivery_refund_exceeds_balance)
    end

    it 'refuses a negative delivery amount' do
      result = Spree::Returns::Refund.call(return_record: received_return, delivery_amount: -1)

      expect(result.error.value).to eq(:refund_amount_negative)
    end

    it 'counts the delivery towards the ceiling on the amount' do
      return_record = received_return
      ceiling = return_record.refund_total + 5

      expect(Spree::Returns::Refund.call(return_record: return_record, delivery_amount: 5, amount: ceiling + 0.01)).to be_failure
      expect(Spree::Returns::Refund.call(return_record: return_record, delivery_amount: 5, amount: ceiling)).to be_success
    end

    it 'never gives back the same delivery twice across returns' do
      first = received_return(quantity: 1)
      Spree::Returns::Refund.call(return_record: first, delivery_amount: 10)
      second = received_return(quantity: 1)

      expect(second.delivery_refundable_total).to eq(2)
      result = Spree::Returns::Refund.call(return_record: second, delivery_amount: 3)
      expect(result.error.value).to eq(:delivery_refund_exceeds_balance)
    end

    it 'frees the delivery a canceled return had claimed' do
      return_record = received_return(quantity: 1)
      return_record.delivery_lines.create!(fulfillment: fulfillment, amount: 12)
      return_record.update_columns(status: 'canceled')

      expect(received_return(quantity: 1).delivery_refundable_total).to eq(12)
    end

    it 'puts the delivery to store credit too' do
      return_record = received_return
      items = return_record.refund_total

      Spree::Returns::Refund.call(return_record: return_record, delivery_amount: 4, refund_method: 'store_credit')

      expect(Spree::StoreCredit.find_by(originator: return_record).amount).to eq(items + 4)
    end
  end
end
