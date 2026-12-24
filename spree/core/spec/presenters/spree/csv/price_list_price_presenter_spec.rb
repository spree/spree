require 'spec_helper'

RSpec.describe Spree::CSV::PriceListPricePresenter do
  use_record_fixtures

  let(:store) { @default_store }
  let(:price_list) { Spree::PriceList.create!(name: 'Price List 1', store: store) }
  let(:product) { spree_products(:shirt).tap { |product| product.update!(name: 'Denim Shirt') } }
  let(:variant) { Spree::Variant.create!(prices: [{ currency: 'USD', amount: 19.99 }], product: product, sku: 'DENIM-M') }

  it 'writes one rung with the import schema headers' do
    price = Spree::Price.create!(
      variant: variant,
      price_list: price_list,
      currency: 'USD',
      min_quantity: 24,
      amount: 16.5,
      compare_at_amount: nil
    )

    row = described_class.new(price).call

    expect(described_class::HEADERS).to eq(%w[sku currency min_quantity price compare_at_price])
    expect(row).to eq(['DENIM-M', 'USD', 24, '16.50', nil])
  end
end
