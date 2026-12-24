require 'spec_helper'
require 'spree/testing_support/label_provider'

RSpec.describe Spree::Fulfillments::StandDownProvider do
  use_record_fixtures

  subject(:service) { described_class.new }

  let(:store) { @default_store }
  let(:fulfillment) { spree_orders(:ready_to_ship).fulfillments.first }
  let(:provider) { Spree::TestingSupport::LabelProvider.new }

  before do
    Spree::TestingSupport::LabelProvider.reset!
    allow(fulfillment).to receive(:provider).and_return(provider)
  end

  def label_with_delivery
    label = Spree::ShippingLabel.create!(
      owner: fulfillment,
      source: 'purchased',
      status: 'purchased',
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

  it 'refunds every active label, then drops the provider dispatch' do
    label = label_with_delivery
    allow(provider).to receive(:cancel_fulfillment).and_call_original

    expect(service.call(fulfillment: fulfillment)).to be_success
    expect(label.reload).to be_refunded
    expect(provider).to have_received(:cancel_fulfillment).with(fulfillment)
  end

  it 'leaves an uploaded label alone — there is nothing to refund' do
    label = Spree::ShippingLabel.create!(
      status: 'purchased',
      carrier: 'ups',
      service: 'Ground',
      tracking_number: '1Z879E93034681',
      cost: 7.25,
      currency: 'USD',
      format: 'pdf',
      source: 'uploaded',
      external_id: nil,
      owner: fulfillment
    )

    service.call(fulfillment: fulfillment)

    expect(label.reload).to be_purchased
  end

  # The goods are not going out either way, so a refused refund never blocks
  # the cancellation — but the merchant is out of pocket, so it is reported.
  it 'reports a refund the carrier refuses without blocking the stand-down' do
    label_with_delivery
    Spree::TestingSupport::LabelProvider.refund_result = false
    allow(Rails.error).to receive(:report)
    allow(provider).to receive(:cancel_fulfillment).and_call_original

    expect(service.call(fulfillment: fulfillment)).to be_success
    expect(Rails.error).to have_received(:report).with(
      instance_of(Spree::Core::LabelRefundFailed), hash_including(source: 'spree.fulfillments.stand_down')
    )
    expect(provider).to have_received(:cancel_fulfillment)
  end
end
