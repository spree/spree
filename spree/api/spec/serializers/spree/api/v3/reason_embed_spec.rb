# frozen_string_literal: true

require 'spec_helper'

# Return, Exchange and Claim all embed their reason the same way, so the three
# are covered together rather than in three near-identical files.
RSpec.describe 'reason embeds' do
  use_record_fixtures

  let(:store) { @default_store }
  let(:return_reason) { Spree::ReturnReason.create!(store: store, name: 'Too big') }
  let(:claim_reason) { Spree::ClaimReason.create!(store: store, name: 'Arrived damaged') }

  def create_return
    fulfillment_item = spree_orders(:shipped).fulfillment_items.first
    Spree::Return.create!(
      order: spree_orders(:shipped), store: store, stock_location: spree_stock_locations(:warehouse),
      reason: return_reason,
      return_line_items: [
        Spree::ReturnLineItem.new(
          fulfillment_item: fulfillment_item, line_item: fulfillment_item.line_item, variant: fulfillment_item.variant, quantity: 1
        )
      ]
    )
  end

  def create_exchange
    fulfillment_item = spree_orders(:shipped).fulfillment_items.first
    replacement = Spree::Variant.create!(product: fulfillment_item.variant.product, prices: [{ currency: 'USD', amount: 19.99 }])
    Spree::Exchange.create!(
      order: spree_orders(:shipped), store: store, stock_location: spree_stock_locations(:warehouse), reason: return_reason,
      exchange_line_items: [
        Spree::ExchangeLineItem.new(
          fulfillment_item: fulfillment_item, line_item: fulfillment_item.line_item, original_variant: fulfillment_item.variant,
          new_variant: replacement, quantity: 1
        )
      ]
    )
  end

  def create_claim
    line_item = spree_orders(:shipped).line_items.first
    Spree::Claim.create!(
      order: spree_orders(:shipped), store: store, reason: claim_reason,
      claim_line_items: [Spree::ClaimLineItem.new(line_item: line_item, variant: line_item.variant, quantity: 1, refund_amount: line_item.price)]
    )
  end

  def serialize(serializer, record, expand: nil)
    params = { store: store, currency: 'USD' }
    params[:expand] = expand if expand
    serializer.new(record, params: params).to_h
  end

  describe 'the store API' do
    it 'embeds a slim reason on a return, an exchange and a claim' do
      records = {
        Spree::Api::V3::ReturnSerializer => create_return,
        Spree::Api::V3::ExchangeSerializer => create_exchange,
        Spree::Api::V3::ClaimSerializer => create_claim
      }

      records.each do |serializer, record|
        embedded = serialize(serializer, record, expand: ['reason'])['reason']

        expect(embedded.keys).to contain_exactly('id', 'name', 'active'), "#{serializer} leaked back-office fields"
        expect(embedded['name']).to eq(record.reason.name)
      end
    end

    it 'omits the reason unless it is expanded' do
      return_record = create_return
      payload = serialize(Spree::Api::V3::ReturnSerializer, return_record)

      expect(payload).not_to have_key('reason')
      expect(payload['reason_id']).to eq(return_reason.prefixed_id)
    end
  end

  describe 'the admin API' do
    it 'embeds the back-office reason' do
      records = {
        Spree::Api::V3::Admin::ReturnSerializer => create_return,
        Spree::Api::V3::Admin::ExchangeSerializer => create_exchange,
        Spree::Api::V3::Admin::ClaimSerializer => create_claim
      }

      records.each do |serializer, record|
        embedded = serialize(serializer, record, expand: ['reason'])['reason']

        expect(embedded).to include('can_be_deleted', 'created_at', 'updated_at')
        expect(embedded['name']).to eq(record.reason.name)
      end
    end
  end
end
