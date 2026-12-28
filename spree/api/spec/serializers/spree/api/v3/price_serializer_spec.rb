require 'spec_helper'

RSpec.describe Spree::Api::V3::PriceSerializer do
  use_record_fixtures

  let(:store) { @default_store }
  let(:product) { spree_products(:shirt).tap { |product| product.update!(prices: [{ currency: 'USD', amount: 19.99 }]) } }
  let(:variant) { product.default_variant }
  let(:price) { variant.prices.first }
  let(:base_params) { { store: store, currency: 'USD' } }

  describe 'store serializer' do
    subject { described_class.new(price, params: base_params).to_h }

    it 'includes amount fields' do
      expect(subject).to include(
        'amount' => '19.99',
        'display_amount' => '$19.99',
        'currency' => 'USD'
      )
    end

    it 'includes nil compare_at fields when not set' do
      expect(subject.values_at('compare_at_amount', 'display_compare_at_amount', 'compare_at_amount_in_cents')).to all(be_nil)
    end

    it 'includes compare_at fields when set' do
      price.update!(compare_at_amount: 29.99)
      expect(subject).to include(
        'compare_at_amount' => '29.99',
        'display_compare_at_amount' => '$29.99'
      )
    end

    # Deprecated until 6.5, so 5.6 storefronts reading them keep working.
    it 'still answers to the deprecated amounts in cents' do
      price.update!(compare_at_amount: 29.99)
      expect(subject).to include('amount_in_cents' => 1999, 'compare_at_amount_in_cents' => 2999)
    end

    it 'hides the amounts in cents when prices are hidden' do
      result = described_class.new(price, params: base_params.merge(hide_prices: true)).to_h
      expect(result.values_at('amount', 'amount_in_cents', 'compare_at_amount_in_cents')).to all(be_nil)
    end

    it 'includes price_list_id when price list is set' do
      price_list = Spree::PriceList.create!(name: 'Price List 1', status: 'active', store: store)
      price_with_list = Spree::Price.create!(variant: variant, amount: 14.99, currency: 'USD', price_list: price_list)
      result = described_class.new(price_with_list, params: base_params).to_h
      expect(result['price_list_id']).to eq(price_list.prefixed_id)
    end
  end
end

RSpec.describe Spree::Api::V3::Admin::PriceSerializer do
  use_record_fixtures

  let(:store) { @default_store }
  let(:product) { spree_products(:shirt).tap { |product| product.update!(prices: [{ currency: 'USD', amount: 19.99 }]) } }
  let(:variant) { product.default_variant }
  let(:price) { variant.prices.first }
  let(:base_params) { { store: store, currency: 'USD' } }

  describe 'admin serializer' do
    subject { described_class.new(price, params: base_params).to_h }

    it 'includes admin-only variant_id and timestamps' do
      expect(subject['variant_id']).to eq(variant.prefixed_id)
      expect(subject.keys).to include('created_at', 'updated_at')
    end
  end
end
