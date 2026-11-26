require 'spec_helper'

RSpec.describe Spree::Api::V3::PriceListProductSerializer do
  let(:price_list) { create(:price_list) }
  let(:product) { create(:product) }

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

  it 'leaves the product nil when the event names none' do
    payload = described_class.new(price_list, params: {}).to_h

    expect(payload['product_id']).to be_nil
  end
end
