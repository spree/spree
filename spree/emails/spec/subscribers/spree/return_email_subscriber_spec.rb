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

  def handle(prefixed_id, name: 'return.refund_completed')
    event = instance_double(Spree::Event, name: name, payload: { 'id' => prefixed_id })
    described_class.new.call(event)
  end

  it 'mails the customer when the refund is completed' do
    create_store_credit(customer: spree_customers(:jane), originator: return_record, amount: 10)

    expect {
      handle(return_record.prefixed_id)
    }.to have_enqueued_job(ActionMailer::MailDeliveryJob).with(
      'Spree::ReturnMailer', 'refunded_email', 'deliver_now', args: [return_record.id]
    )
  end

  it 'sends nothing when the refund was reversed before the email went out' do
    create_refund(
      transaction_id: 'refund-1',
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

  # The EU Consumer Rights Directive asks for a durable acknowledgement of a
  # withdrawal sent through the website.
  it 'acknowledges a request the moment it is opened' do
    expect {
      handle(return_record.prefixed_id, name: 'return.requested')
    }.to have_enqueued_job(ActionMailer::MailDeliveryJob).with(
      'Spree::ReturnMailer', 'requested_email', 'deliver_now', args: [return_record.id]
    )
  end

  it 'tells the customer where to send the goods once approved' do
    expect {
      handle(return_record.prefixed_id, name: 'return.approved')
    }.to have_enqueued_job(ActionMailer::MailDeliveryJob).with(
      'Spree::ReturnMailer', 'approved_email', 'deliver_now', args: [return_record.id]
    )
  end

  it 'sends nothing when the store sends its own emails' do
    store.update!(preferences: store.preferences.merge(send_consumer_transactional_emails: false))

    expect { handle(return_record.prefixed_id, name: 'return.requested') }.not_to have_enqueued_job(ActionMailer::MailDeliveryJob)
  end
end
