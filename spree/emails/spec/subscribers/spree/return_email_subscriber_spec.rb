require 'spec_helper'

describe Spree::ReturnEmailSubscriber do
  use_record_fixtures

  let(:store) { @default_store }
  let(:return_record) do
    fulfillment_item = spree_fulfillment_items(:shipped)
    Spree::Return.create!(
      order: spree_orders(:shipped),
      store: store,
      stock_location: spree_stock_locations(:warehouse),
      status: 'received',
      approved_at: 1.day.ago,
      received_at: Time.current,
      return_line_items: [Spree::ReturnLineItem.new(
        fulfillment_item: fulfillment_item,
        line_item: fulfillment_item.line_item,
        variant: fulfillment_item.variant,
        quantity: 1,
        received_quantity: 1
      )]
    )
  end

  def handle(prefixed_id)
    event = instance_double(Spree::Event, payload: { 'id' => prefixed_id })
    described_class.new.handle(event)
  end

  it 'mails the customer when the refund is completed' do
    Spree::StoreCredit.create!(
      customer: spree_customers(:jane),
      currency: 'USD',
      created_by: spree_admin_users(:admin),
      originator: return_record,
      amount: 10
    )

    expect {
      handle(return_record.prefixed_id)
    }.to have_enqueued_job(ActionMailer::MailDeliveryJob).with(
      'Spree::ReturnMailer', 'refunded_email', 'deliver_now', args: [return_record.id]
    )
  end

  it 'sends nothing when the refund was reversed before the email went out' do
    Spree::Refund.create!(
      transaction_id: 'refund-1',
      reason: Spree::RefundReason.create!(name: 'Goodwill 1'),
      status: 'failed',
      failure_reason: 'Refused by the provider',
      originator: return_record,
      payment: return_record.order.payments.completed.first,
      amount: 10
    )

    expect { handle(return_record.prefixed_id) }.not_to have_enqueued_job(ActionMailer::MailDeliveryJob)
  end

  it 'sends nothing for a return that no longer exists' do
    expect { handle('ret_missing') }.not_to have_enqueued_job(ActionMailer::MailDeliveryJob)
  end
end
