require 'spec_helper'

RSpec.describe Spree::Api::V3::PriceListPriceSerializer do
  use_record_fixtures

  let(:store) { @default_store }
  let(:price_list) { Spree::PriceList.create!(name: 'Price List 1', store: store) }
  let(:product) { spree_products(:shirt) }
  let(:variant) { product.default_variant }

  let(:rung) do
    { variant_id: variant.id, product_id: product.id, currency: 'USD',
      min_quantity: 1, amount: BigDecimal('5'), previous_amount: nil }
  end

  subject(:payload) { described_class.new(price_list, params: rung).to_h }

  it 'names the list and both sides of the rung by prefixed id' do
    expect(payload['price_list_id']).to eq(price_list.prefixed_id)
    expect(payload['variant_id']).to eq(variant.prefixed_id)
    expect(payload['product_id']).to eq(product.prefixed_id)
  end

  it 'carries the rung the amount belongs to' do
    expect(payload['currency']).to eq('USD')
    expect(payload['min_quantity']).to eq(1)
    expect(payload['amount']).to eq('5.0')
  end

  it 'carries no id of its own — a rung is not a record' do
    expect(payload).not_to have_key('id')
  end

  it 'leaves the previous amount out for a rung that was not priced before' do
    expect(payload['previous_amount']).to be_nil
  end

  it 'carries what the rung charged before, when it charged something' do
    payload = described_class.new(price_list, params: rung.merge(previous_amount: BigDecimal('4'))).to_h

    expect(payload['previous_amount']).to eq('4.0')
    expect(payload['amount']).to eq('5.0')
  end

  describe 'the catalog a list prices for' do
    it 'is absent on a standalone list' do
      expect(payload['catalog_id']).to be_nil
    end

    it 'is named when a catalog owns the list' do
      catalog = Spree::Catalog.create!(name: 'Wholesale Catalog 1', active: true, store: store, price_list: price_list)

      payload = described_class.new(price_list.reload, params: rung).to_h

      expect(payload['catalog_id']).to eq(catalog.prefixed_id)
    end
  end
end
