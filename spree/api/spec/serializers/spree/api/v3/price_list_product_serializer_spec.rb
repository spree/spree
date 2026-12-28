require 'spec_helper'

RSpec.describe Spree::Api::V3::PriceListProductSerializer do
  use_record_fixtures

  let(:price_list) { Spree::PriceList.create!(name: 'Price List 1') }
  let(:product) { spree_products(:shirt) }

  subject(:payload) { described_class.new(price_list, params: { product_id: product.id }).to_h }

  it 'names both sides of the membership by prefixed id' do
    expect(payload['price_list_id']).to eq(price_list.prefixed_id)
    expect(payload['product_id']).to eq(product.prefixed_id)
  end

  it 'carries no id of its own — a membership is a pair, not a record' do
    expect(payload).not_to have_key('id')
  end

  it 'still names the product once it has gone' do
    product_id = product.id
    product.really_destroy!

    payload = described_class.new(price_list, params: { product_id: product_id }).to_h

    expect(payload['product_id']).to eq(Spree::Product.prefixed_id_for(product_id))
  end
end
