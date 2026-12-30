require 'spec_helper'
require 'email_spec'

describe Spree::ReturnMailer, type: :mailer do
  use_record_fixtures

  include EmailSpec::Helpers
  include EmailSpec::Matchers

  let(:store) { @default_store }
  let(:order) { spree_orders(:shipped).tap { |order| order.update!(email: 'test@example.com', customer: nil) } }
  let(:return_record) { received_return(order) }

  def received_return(order)
    Spree::Return.create!(
      order: order,
      store: store,
      stock_location: spree_stock_locations(:warehouse),
      status: 'received',
      approved_at: 1.day.ago,
      received_at: Time.current,
      return_line_items: order.fulfillment_items.map do |fulfillment_item|
        Spree::ReturnLineItem.new(
          fulfillment_item: fulfillment_item,
          line_item: fulfillment_item.line_item,
          variant: fulfillment_item.variant,
          quantity: 1,
          received_quantity: 1
        )
      end
    )
  end

  subject(:message) { described_class.refunded_email(return_record) }

  context ':from not set explicitly' do
    it 'falls back to store mail from address' do
      expect(message.from).to eq([store.mail_from_address])
    end
  end

  context ':reply_to not set explicitly' do
    it 'uses store customer support email' do
      expect(message.reply_to).to eq([store.customer_support_email])
    end
  end

  it 'goes to the address on the order' do
    expect(message.to).to eq([order.email])
  end

  it 'names the returned items' do
    variant = return_record.return_line_items.first.variant
    expect(email_body(message)).to include(variant.product.name)
  end

  it 'states how many units were returned, not how many were ordered' do
    line_item = order.line_items.first
    line_item.update_columns(quantity: 3)
    order.fulfillment_items.sole.update_columns(quantity: 3)

    return_line = return_record.return_line_items.sole
    expect(return_line.credited_quantity).to eq(1)

    text = described_class.refunded_email(return_record).text_part.body.to_s

    expect(text).to include('1 x')
    expect(text).not_to include('3 x')
    expect(line_item.reload.quantity).to eq(3)
  end

  it 'omits a returned line the warehouse counted as none' do
    order = spree_orders(:shipped_pair).tap { |order| order.update!(email: 'test@example.com', customer: nil) }
    return_record = received_return(order)
    kept, dropped = return_record.return_line_items.to_a
    kept.line_item.product.update!(name: 'Kept Item')
    dropped.line_item.product.update!(name: 'Dropped Item')
    dropped.update!(received_quantity: 0)

    text = described_class.refunded_email(return_record).text_part.body.to_s

    expect(text).to include('Kept Item')
    expect(text).not_to include('Dropped Item')
    expect(text).not_to include('0 x')
  end

  it 'accepts an id as well as a record' do
    expect(described_class.refunded_email(return_record.id).to).to eq([order.email])
  end

  # Every order-facing document renders the buyer's reference when present —
  # and both parts of it, not just the HTML one.
  context 'when the order carries a purchase order number' do
    before { order.update!(po_number: 'PO-4471') }

    it 'renders it in both parts' do
      expect(message.html_part.body.to_s).to include('PO-4471')
      expect(message.text_part.body.to_s).to include('PO-4471')
    end
  end

  it 'records on the order’s timeline that the refund email was sent', events: true do
    message.deliver_now

    expect(order.activities.where(category: 'emails').sole).to have_attributes(
      kind: 'return.refund_notification_sent', details: { 'return_id' => return_record.prefixed_id, 'number' => return_record.number }
    )
  end

  describe '#requested_email' do
    let(:return_record) { create_return(order: order, memo: 'Too small') }

    subject(:message) { described_class.requested_email(return_record) }

    it 'acknowledges the request, with the items and the customer note' do
      body = email_body(message)

      expect(message.to).to eq([order.email])
      expect(message.subject).to include(return_record.number)
      expect(body).to include(return_record.return_line_items.first.variant.product.name)
      expect(body).to include('Too small')
    end

    # A guest opens the order from the email with its token; a customer from
    # their account.
    it 'links a guest to the order page with its token' do
      expect(email_body(message)).to include("/orders/#{order.prefixed_id}?token=#{order.token}")
    end

    it 'links a customer to their account' do
      order.update_columns(customer_id: spree_customers(:jane).id)

      expect(email_body(described_class.requested_email(return_record.reload))).to include("/account/orders/#{order.prefixed_id}")
    end

    it 'sends nothing once the request was withdrawn' do
      return_record.update_columns(status: 'canceled')

      expect(message.message).to be_a(ActionMailer::Base::NullMail)
    end
  end

  describe '#approved_email' do
    let(:return_record) { create_return(order: order, status: 'approved', approved_at: Time.current) }

    it 'says where to send the items' do
      body = email_body(described_class.approved_email(return_record))

      expect(body).to include(return_record.stock_location.name)
      expect(body).to include('within 14 days')
    end
  end
end
