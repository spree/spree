# frozen_string_literal: true

require 'spec_helper'

# A manual discount is kept out of `discount_total`, which counts promotions
# only, so the Store API names it in `manual_discounts`. Without it a
# storefront cannot add the order's lines up to its total.
RSpec.describe Spree::Api::V3::OrderSerializer do
  use_record_fixtures

  let(:store) { @default_store }
  let(:order) { spree_orders(:placed) }
  let(:line_item) { order.line_items.first }

  def serialize(serializer, record, **params)
    JSON.parse(serializer.new(record, params: { store: store, currency: record.currency, **params }).to_json)
  end

  context 'with a manual discount' do
    before do
      Spree::Orders::Discounts::Create.call(order: order, label: 'Goodwill', value: '10', line_item: line_item)
      Spree::Orders::Fees::Create.call(order: order, attributes: { label: 'Duty', kind: 'duty', amount: 5 })
      order.reload
    end

    it 'lists the manual discount beside the fees, so the lines add up to the total' do
      payload = serialize(described_class, order)

      expect(payload['manual_discounts']).to contain_exactly(
        a_hash_including('label' => 'Goodwill', 'kind' => 'manual', 'amount' => '-10.00', 'line_item_id' => line_item.prefixed_id)
      )
      expect(payload['fees']).to contain_exactly(a_hash_including('label' => 'Duty', 'amount' => '5.00'))

      summed = %w[item_total delivery_total discount_total fee_total additional_tax_total].sum { |key| BigDecimal(payload[key]) } +
               payload['manual_discounts'].sum { |row| BigDecimal(row['amount']) }
      expect(summed).to eq(BigDecimal(payload['total']))
    end

    it 'leaves promotion discounts out of the list' do
      Spree::Discount.create!(order: order, line_item: line_item, kind: 'promotion', amount: -1, label: 'Promo')

      expect(serialize(described_class, order.reload)['manual_discounts'].pluck('label')).to eq(['Goodwill'])
    end

    it 'leaves out a manual discount edited down to nothing' do
      order.discounts.manual.first.update!(amount: 0)

      expect(serialize(described_class, order.reload)['manual_discounts']).to be_empty
    end

    it 'nulls the amounts for a guest the storefront hides prices from' do
      row = serialize(described_class, order, hide_prices: true)['manual_discounts'].first

      expect(row.values_at('amount', 'value')).to eq([nil, nil])
    end

    it 'is left out of the Admin API order, which has its own discounts endpoint' do
      expect(serialize(Spree::Api::V3::Admin::OrderSerializer, order)).not_to have_key('manual_discounts')
    end

    # Only a company's own order endpoints say who the buyer is.
    describe 'the buyer' do
      let(:buyer) { create_customer(email: 'buyer@example.com', first_name: 'Ada', last_name: 'Buyer') }
      let(:group) { Spree::OrderGroup.create!(store: store, customer: buyer, currency: 'USD', email: buyer.email) }

      before { order.update!(customer: buyer, order_group: group) }

      it 'is left out of what guests, the customer and webhooks receive' do
        [serialize(described_class, order), serialize(Spree::Api::V3::OrderGroupSerializer, group.reload),
         order.event_payload, group.event_payload].each do |payload|
          expect(payload.keys.map(&:to_s)).not_to include('buyer')
        end
      end

      it 'is left out of the Admin API, which expands the customer' do
        [serialize(Spree::Api::V3::Admin::OrderSerializer, order, show_buyer: true),
         serialize(Spree::Api::V3::Admin::OrderGroupSerializer, group.reload, show_buyer: true)].each do |payload|
          expect(payload).to include('customer_id' => buyer.prefixed_id)
          expect(payload).not_to have_key('buyer')
        end
      end
    end
  end

  context 'with the return preview' do
    let(:order) { spree_orders(:shipped) }
    let(:params) { { store: store, locale: 'en', currency: store.default_currency, user: nil, includes: [], expand: [] } }

    before { Spree.hooks.register('returns.create.validate', 'Spree::Returns::EligibilityValidator') }

    describe 'returns_eligibility' do
      subject(:eligibility) { described_class.new(order, params: params.merge(returnability: true)).to_h['returns_eligibility'].deep_stringify_keys }

      it 'says the order is open to returns, with the window it closes on' do
        expect(eligibility).to include(
          'eligible' => true,
          'errors' => [],
          'return_window_ends_at' => (order.completed_at + 30.days).iso8601
        )
      end

      it 'gives the reason the create call would give once the window has closed' do
        order.update_columns(completed_at: 60.days.ago)

        expect(eligibility['eligible']).to be(false)
        expect(eligibility['errors'].first).to include('code' => 'outside_return_window')
      end
    end

    # Every rule is advisory for staff, and events never ask, so the customer's
    # verdict stays off the Admin API and webhook payloads.
    it 'is left out unless the Store order page asks' do
      expect(described_class.new(order, params: params).to_h).not_to have_key('returns_eligibility')
    end

    it 'is left out of the admin serializer' do
      admin = Spree::Api::V3::Admin::OrderSerializer.new(order, params: params).to_h

      expect(admin).not_to have_key('returns_eligibility')
      items = Spree::Api::V3::Admin::FulfillmentSerializer.new(order.fulfillments.first, params: params).to_h['items']
      expect(items.first.deep_stringify_keys.keys).to contain_exactly('item_id', 'variant_id', 'quantity')
    end
  end
end
