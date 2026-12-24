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

  it 'keeps every kind of value, with nested keys as strings' do
    values = { color: 'red', priority: 1, keywords: %w[k1 k2], additional_data: { size: 'big', material: 'wool' } }
    product.update!(metadata: values)

    expect(Spree::Product.find(product.id).metadata).to eq(values.deep_stringify_keys)
  end

  it 'can be queried by its values' do
    product.update!(metadata: { color: 'red', priority: 1, keywords: %w[k1 k2], additional_data: { size: 'big' } })

    conditions =
      if Spree::Product.connection.adapter_name == 'PostgreSQL'
        ["metadata->>'color' = 'red'", "metadata->>'priority' = '1'", "metadata->'keywords' @> '[\"k1\"]'",
         "metadata->'additional_data'->>'size' = 'big'"]
      else
        ["JSON_EXTRACT(metadata, '$.color') = 'red'", "JSON_EXTRACT(metadata, '$.priority') = 1",
         "JSON_EXTRACT(metadata, '$.additional_data.size') = 'big'"]
      end

    conditions.each { |condition| expect(Spree::Product.where(condition)).to contain_exactly(product) }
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
