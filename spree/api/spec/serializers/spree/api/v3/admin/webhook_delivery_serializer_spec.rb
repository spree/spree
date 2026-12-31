require 'spec_helper'

RSpec.describe Spree::Api::V3::Admin::WebhookDeliverySerializer do
  let(:store) { @default_store }
  let(:endpoint) { Spree::WebhookEndpoint.create!(name: 'Endpoint 1', url: 'https://example.com/webhooks/1', store: store) }
  let(:delivery) do
    Spree::WebhookDelivery.create!(
      event_name: 'order.created',
      webhook_endpoint: endpoint,
      payload: { 'name' => 'customer.created',
                 'data' => { 'email' => 'customer@example.com' } }
    )
  end

  it 'removes a credential of the payload from a response body saved with it' do
    delivery.update_columns(payload: { 'name' => 'gift_card.issued', 'data' => { 'code' => 'live-code' } }, response_body: 'Got live-code')

    expect(described_class.new(delivery).to_h['response_body']).to eq('Got [REDACTED]')
  end

  # The payload holds the event body, so reading it means reading the record
  # the event is about. Whoever renders this serializer has to say the caller
  # may do that; a reader that says nothing is a reader that did not check.
  describe 'the payload gate' do
    it 'is withheld when no gate is supplied' do
      expect(described_class.new(delivery).to_h['payload']).to be_nil
    end

    it 'is withheld when the gate refuses' do
      serializer = described_class.new(delivery, params: { payload_visible: ->(_delivery) { false } })

      expect(serializer.to_h['payload']).to be_nil
    end

    it 'is rendered when the gate allows' do
      serializer = described_class.new(delivery, params: { payload_visible: ->(_delivery) { true } })

      expect(serializer.to_h['payload']).to include('name' => 'customer.created')
    end
  end
end
