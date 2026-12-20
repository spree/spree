require 'spec_helper'

# The paths a storefront tool may reach, and how an id the caller sent becomes
# one segment of them. That every Store API route is mapped or excluded is
# checked against the routes in spree_api.
RSpec.describe Spree::AgentTools::StoreResourceMap do
  describe '.fetch' do
    it 'finds a resource by its key, as a string or a symbol' do
      expect(described_class.fetch('products').controller).to eq('products')
      expect(described_class.fetch(:product_filters).controller).to eq('products/filters')
    end

    it 'raises for a resource it does not hold, since a tool names its resource in code' do
      expect { described_class.fetch('carts') }.to raise_error(KeyError, /carts/)
    end
  end

  it 'lists every entry, each with Store API paths only' do
    expect(described_class.all).to eq(described_class::ENTRIES)
    expect(described_class.all.flat_map { |entry| entry.paths.values }).to all(start_with('/api/v3/store/'))
  end

  it 'gives every exclusion a reason' do
    expect(described_class::EXCLUDED.values).to all(be_present)
  end

  describe 'Entry#path_for' do
    let(:products) { described_class.fetch('products') }

    it 'returns an index path as it is' do
      expect(products.path_for(:index)).to eq('/api/v3/store/products')
    end

    it 'fills a member path with the id' do
      expect(products.path_for(:show, id: 'prod_abc')).to eq('/api/v3/store/products/prod_abc')
      expect(products.path_for('show', id: 42)).to eq('/api/v3/store/products/42')
    end

    it 'fills a nested path with its parent' do
      entry = described_class::Entry.new(key: 'nested', controller: 'collections/products',
                                         paths: { index: '/api/v3/store/collections/:collection_id/products' })

      expect(entry.path_for(:index, collection_id: 'summer-sale')).to eq('/api/v3/store/collections/summer-sale/products')
    end

    it 'keeps a permalink with a slash in one segment' do
      expect(described_class.fetch('categories').path_for(:show, id: 'clothing/shirts')).
        to eq('/api/v3/store/categories/clothing%2Fshirts')
    end

    it 'encodes dots, so .. is a name rather than a step up the path' do
      expect(products.path_for(:show, id: '..')).to eq('/api/v3/store/products/%2E%2E')
      expect(products.path_for(:show, id: 'a.b')).to eq('/api/v3/store/products/a%2Eb')
      expect(products.path_for(:show, id: '../carts?x=1#y')).to eq('/api/v3/store/products/%2E%2E%2Fcarts%3Fx%3D1%23y')
    end

    it 'gives nil for a missing, blank, array or hash id' do
      expect(products.path_for(:show)).to be_nil
      expect(products.path_for(:show, id: ' ')).to be_nil
      expect(products.path_for(:show, id: ['prod_abc'])).to be_nil
      expect(products.path_for(:show, id: { 'id' => 'prod_abc' })).to be_nil
    end

    it 'gives nil for an action the entry does not serve' do
      expect(described_class.fetch('markets').path_for(:show, id: 'mkt_abc')).to be_nil
    end
  end
end
