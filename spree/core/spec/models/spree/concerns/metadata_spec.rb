require 'spec_helper'

RSpec.describe Spree::Metadata do
  let(:product) do
    Spree::Product.new(
      name: 'Product 1',
      sku: 'PRODUCT-1',
      status: 'active',
      prices: [{ currency: 'USD', amount: 19.99 }]
    )
  end

  # Spree's own serializer: JSON columns load with string keys only, and as nil when empty.
  it 'reads by symbol or string key, and as an empty hash when never set', :aggregate_failures do
    expect(product.metadata).to eq({})

    product.update!(metadata: { color: 'red', size: { width: 1 } })
    metadata = Spree::Product.find(product.id).metadata

    expect(metadata[:color]).to eq('red')
    expect(metadata['size'][:width]).to eq(1)
  end

  describe 'the private_metadata deprecation bridge' do
    it 'reads through to metadata with a warning' do
      product.metadata = { 'key' => 'value' }

      expect(Spree::Deprecation).to receive(:warn).with(/private_metadata is deprecated/)
      expect(product.private_metadata).to eq('key' => 'value')
    end

    it 'writes through to metadata with a warning' do
      expect(Spree::Deprecation).to receive(:warn).with(/private_metadata= is deprecated/)
      product.private_metadata = { 'key' => 'value' }

      expect(product.metadata).to eq('key' => 'value')
    end
  end
end
