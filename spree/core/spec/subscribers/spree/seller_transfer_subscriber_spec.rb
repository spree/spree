require 'spec_helper'

# The ledger's trigger, exercised through the events it actually listens to
# rather than by calling the workflow — the wiring is the thing most likely to
# be wrong, and it fails silently when it is.
RSpec.describe Spree::SellerTransferSubscriber, :events do
  use_record_fixtures

  let(:store) { @default_store }
  let(:seller) { spree_sellers(:northwind) }

  def seller_order
    spree_orders(:shipped).tap { |order| order.update_columns(seller_id: seller.id, total: 100) }
  end

  it 'credits the seller when the order’s goods go out' do
    order = seller_order

    perform_enqueued_jobs(only: Spree::Events::SubscriberJob) { order.publish_event('order.fulfilled') }

    expect(seller.balance('USD')).to eq(100)
  end

  # order.fulfilled is dual-emitted under the legacy name order.shipped for one
  # release. Listening to both would credit twice; the unique index would
  # refuse the second, but relying on that is a rescue rather than a design.
  it 'does not credit again on the legacy event name' do
    order = seller_order

    perform_enqueued_jobs(only: Spree::Events::SubscriberJob) do
      order.publish_event('order.fulfilled')
      order.publish_event('order.shipped')
    end

    expect(Spree::SellerTransfer.count).to eq(1)
  end

  it 'leaves the operator’s own order alone' do
    order = spree_orders(:other_shipped)

    perform_enqueued_jobs(only: Spree::Events::SubscriberJob) { order.publish_event('order.fulfilled') }

    expect(Spree::SellerTransfer.count).to eq(0)
  end

  describe 'a refund afterwards' do
    it 'takes back what it gave' do
      order = seller_order
      payment = order.payments.sole

      perform_enqueued_jobs(only: Spree::Events::SubscriberJob) do
        order.publish_event('order.fulfilled')
        Spree::Refund.create!(
          transaction_id: 'refund-1',
          reason: Spree::RefundReason.create!(name: 'Goodwill 1'),
          status: 'completed',
          payment: payment,
          order: order,
          amount: 40
        )
      end

      expect(seller.balance('USD')).to eq(60)
    end
  end
end
