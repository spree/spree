# frozen_string_literal: true

require 'spec_helper'

# A shopper sees only the payments that count toward what they bought. A
# declined attempt is kept as a failed payment for the merchant's reports, and
# a void or invalid one paid for nothing, so the Store API leaves them out
# while the Admin API still lists every payment.
RSpec.describe Spree::Api::V3::PurchaseSummary do
  let(:store) { @default_store }

  def serialize(serializer, record, **params)
    JSON.parse(serializer.new(record, params: { store: store, currency: record.currency, **params }).to_json)
  end

  def payment_ids(payload)
    payload['payments'].map { |payment| payment['id'] }
  end

  context 'on an order' do
    let(:order) { create(:completed_order_with_totals, store: store) }
    let!(:completed) { create(:payment, order: order, amount: order.total, status: 'completed') }
    let!(:hidden) do
      %w[failed void invalid].map { |status| create(:payment, order: order, amount: order.total, status: status) }
    end

    it 'lists only the payments that count to the shopper' do
      expect(payment_ids(serialize(Spree::Api::V3::OrderSerializer, order.reload))).to eq([completed.prefixed_id])
    end

    it 'still lists every payment in the Admin API' do
      payload = serialize(Spree::Api::V3::Admin::OrderSerializer, order.reload, expand: ['payments'])

      expect(payment_ids(payload)).to match_array([completed, *hidden].map(&:prefixed_id))
    end
  end

  context 'on a cart' do
    let(:cart) { create(:cart_ready_for_delivery, store: store) }

    it 'leaves a declined attempt out' do
      create(:payment, cart: cart, order: nil, amount: cart.total, status: 'failed')

      expect(serialize(Spree::Api::V3::CartSerializer, cart.reload)['payments']).to be_empty
    end
  end
end
