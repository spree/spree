require 'spec_helper'

RSpec.describe Spree::AgentTools::Shopping::Ucp do
  let(:product) do
    {
      'id' => 'prod_1', 'slug' => 'linen-shirt', 'name' => 'Linen Shirt', 'description' => 'Soft.', 'description_html' => '<p>Soft.</p>',
      'storefront_url' => 'https://shop.example.com/products/linen-shirt', 'thumbnail_url' => nil, 'tags' => [],
      'categories' => [{ 'id' => 'ctg_1', 'name' => 'Shirts' }],
      'option_types' => [{ 'id' => 'ot_1', 'name' => 'size', 'label' => 'Size' }],
      'option_values' => [{ 'id' => 'ov_1', 'label' => 'S', 'option_type_id' => 'ot_1' }],
      'variants' => [
        { 'id' => 'variant_1', 'sku' => 'LS-S', 'options_text' => 'Size: S', 'purchasable' => true, 'in_stock' => true,
          'price' => { 'amount' => '19.99', 'currency' => 'USD' }, 'original_price' => { 'amount' => '25.00', 'currency' => 'USD' },
          'option_values' => [{ 'id' => 'ov_1', 'label' => 'S', 'option_type_label' => 'Size' }] },
        { 'id' => 'variant_2', 'purchasable' => false, 'in_stock' => false, 'backorderable' => true,
          'price' => { 'amount' => '29.99', 'currency' => 'USD' } }
      ]
    }
  end

  describe '.product' do
    subject(:ucp_product) { described_class.product(product) }

    it 'converts prices to minor units, and only here' do
      expect(ucp_product[:price_range]).to eq(min: { amount: 1999, currency: 'USD' }, max: { amount: 2999, currency: 'USD' })
      expect(ucp_product[:list_price_range]).to eq(min: { amount: 2500, currency: 'USD' }, max: { amount: 2500, currency: 'USD' })
    end

    it 'links to the product page and lists its options' do
      expect(ucp_product).to include(id: 'prod_1', handle: 'linen-shirt', url: 'https://shop.example.com/products/linen-shirt',
                                     categories: [{ value: 'Shirts' }], options: [{ name: 'Size', values: [{ id: 'ov_1', label: 'S' }] }])
    end

    it 'says which variants can be bought now' do
      expect(ucp_product[:variants].pluck(:availability)).to eq(
        [{ available: true, status: 'in_stock' }, { available: false, status: 'backorder' }]
      )
    end

    # UCP features the first variant, so it is the one the storefront shows.
    it 'lists the buy box variant first, else the default one' do
      expect(described_class.product(product.merge('buy_box_variant_id' => 'variant_2'))[:variants].pluck(:id)).
        to eq(%w[variant_2 variant_1])
      expect(described_class.product(product.merge('default_variant_id' => 'variant_2'))[:variants].pluck(:id)).
        to eq(%w[variant_2 variant_1])
    end

    it 'offers the default variant of a product with no option variants' do
      single = product.merge('variants' => [], 'default_variant' => { 'id' => 'variant_9', 'purchasable' => true })

      expect(described_class.product(single)[:variants].pluck(:id)).to eq(['variant_9'])
    end

    it 'leaves out a link when the store has no storefront' do
      expect(described_class.product(product.merge('storefront_url' => nil))).not_to have_key(:url)
    end
  end

  describe '.minor and .major' do
    it 'uses each currency\'s own minor unit' do
      expect(described_class.minor('1500', 'JPY')).to eq(1500)
      expect(described_class.major(1500, 'JPY')).to eq('1500')
      expect(described_class.major('2550', 'USD')).to eq('25.50')
    end

    it 'reads only whole, positive numbers of minor units' do
      ['12.5', '-1', '0x10', 1.5, nil, '1' * 20].each { |value| expect(described_class.major(value, 'USD')).to be_nil }
    end
  end

  describe '.error' do
    it 'is a normal answer that names the capability, the code and the path' do
      expect(described_class.error('invalid', 'Fix it.', :catalog_search, severity: 'recoverable', path: '$.catalog')).to eq(
        ucp: { version: described_class::VERSION, status: 'error',
               capabilities: { 'dev.ucp.shopping.catalog.search' => [{ version: described_class::VERSION }] } },
        messages: [{ type: 'error', code: 'invalid', content: 'Fix it.', severity: 'recoverable', path: '$.catalog' }]
      )
    end
  end
end
