require 'spec_helper'

RSpec.describe Spree::ShippingLabels::ConfirmRefund do
  use_record_fixtures

  subject(:service) { described_class.new }

  let(:store) { @default_store }
  let(:fulfillment) { spree_orders(:ready_to_ship).fulfillments.first }

  def label_with_delivery(status: 'purchased')
    label = Spree::ShippingLabel.create!(
      owner: fulfillment,
      source: 'purchased',
      status: status,
      carrier: 'ups',
      service: 'Ground',
      tracking_number: '1Z879E930346800',
      external_id: 'shp_100',
      cost: 7.25,
      currency: 'USD',
      format: 'pdf'
    )
    Spree::Delivery.create!(owner: fulfillment, store: store, shipping_label: label, tracking_number: label.tracking_number, carrier: 'ups')
    fulfillment.deliveries.reset
    label
  end

  it 'settles a refund the carrier answered later', events: true do
    label = Spree::ShippingLabel.create!(
      source: 'purchased',
      carrier: 'ups',
      service: 'Ground',
      tracking_number: '1Z879E93034681',
      external_id: 'shp_1',
      cost: 7.25,
      currency: 'USD',
      format: 'pdf',
      owner: fulfillment,
      status: 'refund_requested'
    )
    allow(Spree::Events).to receive(:publish).and_call_original

    result = service.call(shipping_label: label, refunded_at: 1.hour.ago)

    expect(result).to be_success
    expect(label.reload).to be_refunded
    expect(label.refunded_at).to be_within(1.second).of(1.hour.ago)
    expect(Spree::Events).to have_received(:publish).with('shipping_label.refunded', anything, anything)
  end

  it 'refuses a label the carrier was never asked about' do
    label = Spree::ShippingLabel.create!(
      source: 'purchased',
      status: 'purchased',
      carrier: 'ups',
      service: 'Ground',
      tracking_number: '1Z879E93034682',
      external_id: 'shp_2',
      cost: 7.25,
      currency: 'USD',
      format: 'pdf',
      owner: fulfillment
    )

    expect(service.call(shipping_label: label)).to be_failure
    expect(label.reload).to be_purchased
  end
  # Same rule as the synchronous refund: postage voided before the parcel
  # moved leaves no consignment behind.
  it 'drops the consignment when the parcel never shipped' do
    label = label_with_delivery(status: 'refund_requested')

    service.call(shipping_label: label)

    expect(label.reload).to be_refunded
    expect(label.delivery).to be_nil
  end

  it 'keeps the consignment once the parcel has travelled' do
    label = label_with_delivery(status: 'refund_requested')
    fulfillment.update!(status: 'fulfilled', fulfilled_at: Time.current)

    service.call(shipping_label: label)

    expect(label.reload.delivery).to be_present
  end

  # Carriers retry webhooks. Two confirmations for the same label must settle
  # it once and announce it once, or downstream handlers run twice.
  it 'settles once when the carrier confirms twice' do
    label = Spree::ShippingLabel.create!(
      source: 'purchased',
      carrier: 'ups',
      service: 'Ground',
      tracking_number: '1Z879E93034683',
      external_id: 'shp_3',
      cost: 7.25,
      currency: 'USD',
      format: 'pdf',
      owner: fulfillment,
      status: 'refund_requested'
    )
    second_view = Spree::ShippingLabel.find(label.id)

    expect(label).to receive(:publish_event).with('shipping_label.refunded').once.and_call_original
    expect(second_view).not_to receive(:publish_event)

    expect(service.call(shipping_label: label)).to be_success
    expect(service.call(shipping_label: second_view)).to be_success
    expect(label.reload).to be_refunded
  end
end
