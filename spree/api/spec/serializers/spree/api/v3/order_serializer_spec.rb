# frozen_string_literal: true

require 'spec_helper'

# A manual discount is kept out of `discount_total`, which counts promotions
# only, so the Store API names it in `manual_discounts`. Without it a
# storefront cannot add the order's lines up to its total.
RSpec.describe Spree::Api::V3::OrderSerializer do
  let(:store) { @default_store }
  let(:order) { create(:completed_order_with_totals, store: store, line_items_count: 1) }
  let(:line_item) { order.line_items.first }

  def serialize(serializer, record, **params)
    JSON.parse(serializer.new(record, params: { store: store, currency: record.currency, **params }).to_json)
  end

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
    create(:discount, order: order, line_item: line_item, kind: 'promotion', amount: -1, label: 'Promo')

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
end
