require 'spec_helper'

# What each storefront tool asks the Store API for, and how it shapes the
# answer. The dispatch is stubbed at its boundary: core has no API routes.
# What the Store API itself returns to these requests is covered end to end
# in spree_api.
RSpec.describe 'Storefront agent tools' do
  let(:context) do
    Spree::AgentTools::Context.new(store: @default_store, api_key: build(:api_key, :publishable, store: @default_store))
  end
  let(:dispatch) { instance_double(Spree::AgentTools::ApiDispatch) }
  let(:requests) { [] }
  let(:answer) { ok('data' => [], 'meta' => { 'count' => 0 }) }

  before do
    allow(Spree::AgentTools::ApiDispatch).to receive(:new).with(context).and_return(dispatch)
    allow(dispatch).to receive(:call) do |**request|
      requests << request
      answer
    end
  end

  def ok(body)
    Spree::AgentTools::ApiDispatch::Response.new(status: 200, body: body, headers: {})
  end

  def failed(status, body)
    Spree::AgentTools::ApiDispatch::Response.new(status: status, body: body, headers: {})
  end

  def run(name, **arguments)
    "Spree::AgentTools::Storefront::#{name}".constantize.new(context).call(**arguments)
  end

  def request
    expect(requests.size).to eq(1)
    expect(requests.first[:method]).to eq(:get)
    requests.first
  end

  describe 'a list' do
    it 'reports the store\'s count and the next page beside the records' do
      allow(dispatch).to receive(:call).and_return(
        ok('data' => [{ 'id' => 'ctg_a' }, { 'id' => 'ctg_b' }], 'meta' => { 'count' => 7, 'page' => 1, 'pages' => 4, 'next' => 2 })
      )

      expect(run('ListCategories')).to eq(
        total: 7, count: 2, page: 1, pages: 4, next_page: 2, records: [{ 'id' => 'ctg_a' }, { 'id' => 'ctg_b' }]
      )
    end

    it 'counts the records itself when the endpoint sends no meta' do
      allow(dispatch).to receive(:call).and_return(ok('data' => [{ 'id' => 'mkt_a' }]))

      expect(run('ListMarkets')).to eq(total: 1, count: 1, records: [{ 'id' => 'mkt_a' }])
    end

    it 'asks for ten records unless told otherwise, and between 1 and 100' do
      run('ListCollections')
      run('ListCollections', limit: 5000)
      run('ListCollections', limit: 0)

      expect(requests.map { |sent| sent.dig(:params, :limit) }).to eq([10, 100, 1])
    end

    it 'asks for a page between 1 and 10,000' do
      [nil, 0, 3, 10**20].each { |page| run('ListCollections', page: page) }

      expect(requests.map { |sent| sent.dig(:params, :page) }).to eq([1, 1, 3, 10_000])
    end

    it 'joins lists and leaves out blank arguments' do
      run('ListCategories', expand: %w[children ancestors], sort: '', filters: {}, locale: nil)

      expect(request[:params]).to eq(expand: 'children,ancestors', limit: 10, page: 1)
    end
  end

  describe 'a refusal' do
    it 'repeats the Store API\'s own message' do
      allow(dispatch).to receive(:call).
        and_return(failed(404, 'error' => { 'code' => 'record_not_found', 'message' => 'Product not found' }))

      expect(run('GetProduct', id: 'prod_missing')).to eq(error: 'Product not found')
    end

    it 'says plainly that the arguments could not be read, rather than repeating an exception' do
      allow(dispatch).to receive(:call).and_return(
        failed(400, 'error' => { 'code' => 'invalid_request', 'message' => 'wrong number of arguments (given 1, expected 2)' })
      )

      expect(run('SearchProducts', filters: { 'price_between' => 'cheap' })).
        to eq(error: Spree::AgentTools::Storefront::BaseTool::UNREADABLE_ARGUMENTS)
    end

    it 'names the status when the body is not JSON' do
      allow(dispatch).to receive(:call).and_return(failed(500, nil))

      expect(run('GetStore')).to eq(error: 'The request failed (500).')
    end

    it 'asks for the id without dispatching when none is given' do
      expect(run('GetProduct', id: ' ')).to eq(error: 'Pass the id to look up.')
      expect(requests).to be_empty
    end

    it 'refuses filters that are not an object' do
      expect { run('ListCategories', filters: 'top level') }.to raise_error(ArgumentError, /filters must be an object/)
    end
  end

  describe 'search_products' do
    it 'reads the products index with the summary fields, filters and the shopper\'s market' do
      run('SearchProducts', query: 'linen', category_id: 'ctg_a', filters: { 'price_gte' => '20' }, sort: '-price',
                            expand: ['variants'], currency: 'EUR', locale: 'de', country: 'DE')

      expect(request[:path]).to eq('/api/v3/store/products')
      expect(request[:params]).to eq(
        q: { 'price_gte' => '20', 'search' => 'linen', 'in_category' => 'ctg_a' }, sort: '-price',
        fields: Spree::AgentTools::Storefront::SearchProducts::DEFAULT_FIELDS.join(','), expand: 'variants',
        currency: 'EUR', locale: 'de', country: 'DE', limit: 10, page: 1
      )
    end

    it 'keeps a search or category given in filters when the argument is left out, whatever the key type' do
      run('SearchProducts', filters: { in_category: 'ctg_a', 'search' => 'linen' })
      run('SearchProducts', query: 'wool', filters: { 'search' => 'linen' })

      expect(requests.map { |sent| sent.dig(:params, :q) }).
        to eq([{ 'in_category' => 'ctg_a', 'search' => 'linen' }, { 'search' => 'wool' }])
    end

    it 'reads a collection through its own endpoint' do
      run('SearchProducts', collection_id: 'summer-sale', fields: ['name'])

      expect(request[:path]).to eq('/api/v3/store/collections/summer-sale/products')
      expect(request[:params]).to eq(fields: 'name', limit: 10, page: 1)
    end
  end

  describe 'a product\'s storefront link' do
    let(:store) { create(:store, preferred_storefront_url: 'https://shop.example.com') }
    let(:context) { Spree::AgentTools::Context.new(store: store, api_key: build(:api_key, :publishable, store: store)) }
    let(:product) { create(:product, store: store, slug: 'linen-shirt') }

    it 'is added to each product a search finds, at the storefront\'s /products/<slug>' do
      allow(dispatch).to receive(:call).and_return(ok('data' => [{ 'id' => product.prefixed_id, 'slug' => 'linen-shirt' }]))

      expect(run('SearchProducts', query: 'linen')[:records]).to eq(
        [{ 'id' => product.prefixed_id, 'slug' => 'linen-shirt', 'storefront_url' => 'https://shop.example.com/products/linen-shirt' }]
      )
    end

    it 'is added when the search asked for fields without the slug' do
      allow(dispatch).to receive(:call).and_return(ok('data' => [{ 'id' => product.prefixed_id }]))

      expect(run('SearchProducts', fields: ['name'])[:records].first['storefront_url']).
        to eq('https://shop.example.com/products/linen-shirt')
    end

    it 'is added to the product get_product reads' do
      allow(dispatch).to receive(:call).and_return(ok('id' => product.prefixed_id, 'name' => 'Linen Shirt'))

      expect(run('GetProduct', id: 'linen-shirt')['storefront_url']).to eq('https://shop.example.com/products/linen-shirt')
    end

    # The Store API finds a translated slug only in its own locale, and the
    # link names none, so it carries the slug every locale finds.
    it 'uses the slug in the store\'s default locale, not a translated one',
       if: Spree::Product.include?(Spree::TranslatableResource) do
      product.save!
      Mobility.with_locale(:fr) { product.update!(name: 'Chemise en lin', slug: 'chemise-en-lin') }
      allow(dispatch).to receive(:call).and_return(ok('id' => product.prefixed_id, 'slug' => 'chemise-en-lin'))

      expect(run('GetProduct', id: product.prefixed_id, locale: 'fr')['storefront_url']).
        to eq('https://shop.example.com/products/linen-shirt')
    end

    it 'falls back to the store\'s own address when no storefront address is set' do
      store.update!(preferred_storefront_url: nil)
      allow(dispatch).to receive(:call).and_return(ok('id' => product.prefixed_id))

      expect(run('GetProduct', id: product.prefixed_id)['storefront_url']).to eq("#{store.formatted_url}/products/linen-shirt")
    end

    it 'is not added to a refusal or to a record that is not a product' do
      allow(dispatch).to receive(:call).and_return(failed(404, 'error' => { 'message' => 'Product not found' }))
      expect(run('GetProduct', id: 'prod_missing')).to eq(error: 'Product not found')

      allow(dispatch).to receive(:call).and_return(ok('id' => 'prod_unknown'))
      expect(run('GetProduct', id: 'prod_unknown')).to eq('id' => 'prod_unknown')
    end
  end

  describe 'get_product_filters' do
    it 'reads the facets for the same search' do
      run('GetProductFilters', query: 'linen', category_id: 'clothing/shirts', collection_id: 'coll_a',
                               filters: { price_gte: '5' }, currency: 'EUR', locale: 'de', country: 'DE')

      expect(request[:path]).to eq('/api/v3/store/products/filters')
      expect(request[:params]).to eq(q: { 'price_gte' => '5', 'search' => 'linen' }, category_id: 'clothing/shirts',
                                     collection_id: 'coll_a', currency: 'EUR', locale: 'de', country: 'DE')
    end
  end

  describe 'reading one record' do
    let(:answer) { ok('id' => 'x_1', 'name' => 'Read') }

    {
      'GetProduct' => [{ id: 'linen-shirt', expand: %w[variants media], currency: 'EUR', locale: 'de', country: 'DE' },
                       '/api/v3/store/products/linen-shirt',
                       { expand: 'variants,media', currency: 'EUR', locale: 'de', country: 'DE' }],
      'GetCategory' => [{ id: 'clothing/shirts', expand: ['children'], locale: 'de' },
                        '/api/v3/store/categories/clothing%2Fshirts', { expand: 'children', locale: 'de' }],
      'GetCollection' => [{ id: 'summer-sale', locale: 'de' }, '/api/v3/store/collections/summer-sale', { locale: 'de' }],
      'GetPolicy' => [{ id: 'return-policy', locale: 'de' }, '/api/v3/store/policies/return-policy', { locale: 'de' }],
      'GetStore' => [{ locale: 'de' }, '/api/v3/store/store', { locale: 'de' }]
    }.each do |tool, (arguments, path, params)|
      it "#{tool} reads #{path} and returns the record" do
        expect(run(tool, **arguments)).to eq('id' => 'x_1', 'name' => 'Read')
        expect(request).to include(path: path, params: params)
      end
    end
  end

  describe 'the other lists' do
    {
      'ListCategories' => [{ filters: { 'depth_eq' => 0 }, sort: 'name', locale: 'de' }, '/api/v3/store/categories',
                           { q: { 'depth_eq' => 0 }, sort: 'name', locale: 'de', limit: 10, page: 1 }],
      'ListCollections' => [{ filters: { 'permalink_cont' => 'sale' }, limit: 20, page: 2 }, '/api/v3/store/collections',
                            { q: { 'permalink_cont' => 'sale' }, limit: 20, page: 2 }],
      'ListMarkets' => [{ locale: 'de' }, '/api/v3/store/markets', { locale: 'de', limit: 10, page: 1 }],
      'ListPolicies' => [{ locale: 'de' }, '/api/v3/store/policies', { limit: 100, locale: 'de', page: 1 }],
      'ListDeliveryMethods' => [{ fulfillment_type: 'pickup', limit: 5, page: 3 }, '/api/v3/store/delivery_methods',
                                { fulfillment_type: 'pickup', limit: 5, page: 3 }]
    }.each do |tool, (arguments, path, params)|
      it "#{tool} reads #{path}" do
        run(tool, **arguments)

        expect(request).to include(path: path, params: params)
      end
    end
  end
end
