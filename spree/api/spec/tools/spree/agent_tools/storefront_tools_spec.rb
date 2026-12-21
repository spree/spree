require 'spec_helper'

# The storefront tools read the Store API as a storefront would, with the
# publishable key alone: what they return is what that key may see.
RSpec.describe 'Storefront agent tools' do
  let(:store) { @default_store }
  let(:api_key) { create(:api_key, :publishable, store: store) }
  let(:context) do
    Spree::AgentTools::Context.new(
      store: store, api_key: api_key,
      request_headers: { 'HTTP_X_SPREE_API_KEY' => api_key.token, 'HTTP_HOST' => 'www.example.com' }
    )
  end

  def tool(name)
    Spree.store_agent_tools.find_for(name, context)
  end

  let!(:category) { create(:category, name: 'Shirts', taxonomy: create(:taxonomy, store: store)) }
  let!(:shirt) { create(:product, store: store, status: 'active', name: 'Linen Shirt', categories: [category]) }
  let!(:mug) { create(:product, store: store, status: 'active', name: 'Stoneware Mug') }
  let!(:draft) { create(:product, store: store, status: 'draft', name: 'Linen Draft') }
  let!(:elsewhere) { create(:product, store: create(:store), status: 'active', name: 'Linen Elsewhere') }

  it 'are all filed on the storefront and read-only' do
    tools = Spree.store_agent_tools.to_a

    expect(tools).to be_present
    expect(tools.map(&:audience).uniq).to eq([:store])
    expect(tools.none?(&:mutating?)).to be(true)
    expect(tools.map(&:title)).to all(be_present)
  end

  # The UCP tools take their parameters under `catalog`, as the
  # specification nests them, and answer with its objects.
  def search(**catalog)
    tool('search_catalog').call(catalog: catalog)
  end

  def product_ids(answer)
    answer[:products].pluck(:id)
  end

  describe 'search_catalog' do
    it 'finds active products of this store by words, and nothing else' do
      answer = search(query: 'Linen')

      expect(product_ids(answer)).to eq([shirt.prefixed_id])
      expect(answer.dig(:ucp, :capabilities).keys).to eq(['dev.ucp.shopping.catalog.search'])
    end

    it 'browses a category, by the value a product names it with' do
      value = search(query: 'Linen')[:products].first.dig(:categories, 0, :value)

      expect(value).to eq(category.prefixed_id)
      expect(product_ids(search(filters: { categories: [value] }))).to eq([shirt.prefixed_id])
    end

    # A variant has to have a value of every option named, any of the
    # values named for each: a blue XL, not a blue small beside a red XL.
    it 'filters by option values, as get_product_filters lists them' do
      color = create(:option_type, name: 'color', presentation: 'Color')
      size = create(:option_type, name: 'size', presentation: 'Size')
      blue = create(:option_value, option_type: color, name: 'blue')
      red = create(:option_value, option_type: color, name: 'red')
      xl = create(:option_value, option_type: size, name: 'xl')
      small = create(:option_value, option_type: size, name: 'small')
      create(:variant, product: shirt, option_values: [blue, small])
      create(:variant, product: shirt, option_values: [red, xl])
      create(:variant, product: mug, option_values: [blue, xl])

      facet = tool('get_product_filters').call['filters'].find { |filter| filter['id'] == color.prefixed_id }
      expect(facet['options'].pluck('id')).to include(blue.prefixed_id)

      expect(product_ids(search(filters: { options: [blue.prefixed_id] }))).to contain_exactly(shirt.prefixed_id, mug.prefixed_id)
      expect(product_ids(search(filters: { options: [blue.prefixed_id, xl.prefixed_id] }))).to eq([mug.prefixed_id])
      expect(product_ids(search(filters: { options: [blue.prefixed_id, red.prefixed_id, xl.prefixed_id] }))).
        to contain_exactly(shirt.prefixed_id, mug.prefixed_id)
    end

    it 'keeps only products that can be bought now when asked' do
      mug.default_variant.update!(track_inventory: true)
      mug.default_variant.stock_levels.update_all(count_on_hand: 0, backorderable: false)
      shirt.default_variant.stock_levels.update_all(count_on_hand: 5)

      expect(product_ids(search(filters: { in_stock: true }))).to eq([shirt.prefixed_id])
      expect(product_ids(search(filters: { in_stock: false }))).to contain_exactly(shirt.prefixed_id, mug.prefixed_id)
    end

    it 'offers no cursor past the last page a search can reach' do
      stub_const('Spree::AgentTools::Storefront::BaseTool::MAX_PAGE', 1)

      pagination = search(pagination: { limit: 1 })[:pagination]

      expect(pagination).to include(has_next_page: false)
      expect(pagination).not_to have_key(:cursor)
    end

    it 'filters by price in minor units' do
      shirt.default_variant.set_price('USD', 40)
      mug.default_variant.set_price('USD', 12.5)

      expect(product_ids(search(filters: { price: { max: 2000 } }))).to eq([mug.prefixed_id])
      expect(product_ids(search(filters: { price: { min: 1251 } }))).to eq([shirt.prefixed_id])
    end

    it 'refuses a price that is not a whole number of minor units' do
      answer = search(filters: { price: { min: '12.50' } })

      expect(answer.dig(:messages, 0)).to include(code: 'invalid', path: '$.catalog.filters.price')
    end

    it 'gives prices in minor units and lists the variants that can be bought' do
      shirt.default_variant.set_price('USD', 19.99)

      product = search(query: 'Linen')[:products].first

      expect(product.dig(:price_range, :min)).to eq(amount: 1999, currency: 'USD')
      expect(product[:variants].first[:id]).to eq(shirt.default_variant.prefixed_id)
      expect(product.dig(:description, :plain)).to be_a(String)
    end

    it 'pages with the cursor it hands out' do
      first = search(pagination: { limit: 1 })

      expect(first[:pagination]).to include(has_next_page: true, cursor: '2', total_count: 2)
      expect(product_ids(search(pagination: { limit: 1, cursor: first.dig(:pagination, :cursor) }))).
        not_to eq(product_ids(first))
    end

    it 'keeps a limit and a page in bounds' do
      expect_any_instance_of(Spree::AgentTools::ApiDispatch).to receive(:call).
        with(hash_including(params: hash_including(limit: 50, page: 1))).and_call_original

      search(pagination: { limit: 5000, cursor: '1' * 30 })
    end

    it 'answers a catalog that is not an object with a message naming the fix' do
      answer = tool('search_catalog').call(catalog: 'cheap')

      expect(answer.dig(:ucp, :status)).to eq('error')
      expect(answer.dig(:messages, 0)).to include(code: 'invalid', path: '$.catalog')
    end
  end

  describe 'context' do
    let(:germany) { create(:country, iso: 'DE', iso3: 'DEU', name: 'Germany') }

    before do
      create(:market, store: store, name: 'Europe', currency: 'EUR', countries: [germany])
      shirt.default_variant.set_price('EUR', 20)
    end

    it 'picks the market by the shopper\'s country, which decides the currency' do
      answer = search(query: 'Linen', context: { address_country: 'DE' })

      expect(answer[:products].first.dig(:price_range, :min)).to eq(amount: 2000, currency: 'EUR')
    end

    it 'uses a currency only when that market sells in it' do
      answer = search(query: 'Linen', context: { address_country: 'DE', currency: 'USD' })
      expect(answer[:products].first.dig(:price_range, :min, :currency)).to eq('EUR')

      answer = search(query: 'Linen', context: { currency: 'EUR' })
      expect(answer[:products].first.dig(:price_range, :min, :currency)).to eq('USD')
    end

    it 'reads a price filter in the currency of the market' do
      expect(product_ids(search(query: 'Linen', filters: { price: { max: 2000 } }, context: { address_country: 'DE' }))).
        to eq([shirt.prefixed_id])
      expect(product_ids(search(query: 'Linen', filters: { price: { max: 1999 } }, context: { address_country: 'DE' }))).
        to be_empty
    end

    # UCP reads the bounds in the context's currency, and the store does
    # not convert: the filter is left out, and the agent told so.
    it 'leaves out a price filter in a currency the market does not sell in, and says so' do
      answer = search(query: 'Linen', filters: { price: { max: 1 } }, context: { address_country: 'DE', currency: 'JPY' })

      expect(product_ids(answer)).to eq([shirt.prefixed_id])
      expect(answer[:messages]).to contain_exactly(include(code: 'filter_not_applied', path: '$.catalog.filters.price'))
    end

    it 'sends the language as the locale' do
      expect_any_instance_of(Spree::AgentTools::ApiDispatch).to receive(:call).
        with(hash_including(params: hash_including(locale: 'de', country: 'DE'))).and_call_original

      search(context: { address_country: 'DE', language: 'de' })
    end
  end

  # What a report names the call by: the route, not what the agent typed.
  it 'announces each call with the pattern of the route that answered' do
    payloads = []
    ActiveSupport::Notifications.subscribed(->(*, payload) { payloads << payload }, 'dispatch.spree_agent_tools') do
      tool('get_product').call(catalog: { id: 'linen' })
    end

    expect(payloads.first).to include(path: '/api/v3/store/products/linen', route: '/api/v3/store/products/:id', status: 404)
  end

  describe 'get_product' do
    it 'reads a product by id, handle or a variant\'s id' do
      variant = create(:variant, product: shirt)

      [shirt.prefixed_id, shirt.slug, variant.prefixed_id].each do |id|
        expect(tool('get_product').call(catalog: { id: id }).dig(:product, :id)).to eq(shirt.prefixed_id)
      end
    end

    it 'features the variant its id named' do
      create(:variant, product: shirt)
      wanted = create(:variant, product: shirt)

      product = tool('get_product').call(catalog: { id: wanted.prefixed_id })[:product]

      expect(product[:variants].first[:id]).to eq(wanted.prefixed_id)
    end

    it 'lists the variants with the chosen options first' do
      size = create(:option_type, name: 'size', presentation: 'Size')
      small = create(:option_value, option_type: size, name: 's', presentation: 'S')
      large = create(:option_value, option_type: size, name: 'l', presentation: 'L')
      shirt.option_types << size
      create(:variant, product: shirt, option_values: [small])
      wanted = create(:variant, product: shirt, option_values: [large])

      product = tool('get_product').call(catalog: { id: shirt.slug, selected: [{ name: 'Size', label: 'L' }] })[:product]

      expect(product[:variants].first[:id]).to eq(wanted.prefixed_id)
      expect(product[:options].first[:values].pluck(:label)).to contain_exactly('S', 'L')
    end

    # `filters` names the facets route, which answers with no product.
    it 'answers not_found for an id that names another route' do
      expect(tool('get_product').call(catalog: { id: 'filters' }).dig(:messages, 0, :code)).to eq('not_found')
      expect(tool('lookup_catalog').call(catalog: { ids: ['filters'] })[:messages]).
        to eq([{ type: 'info', code: 'not_found', content: 'filters' }])
    end

    it 'cannot read a draft, or another store\'s product, and says so in a message' do
      [draft, elsewhere].each do |product|
        answer = tool('get_product').call(catalog: { id: product.prefixed_id })

        expect(answer.dig(:ucp, :status)).to eq('error')
        expect(answer.dig(:messages, 0, :code)).to eq('not_found')
      end
    end
  end

  describe 'lookup_catalog' do
    it 'reads several products by product or variant id, and says which id each variant matched' do
      variant = create(:variant, product: shirt)

      answer = tool('lookup_catalog').call(catalog: { ids: [variant.prefixed_id, mug.prefixed_id] })

      shirt_answer = answer[:products].find { |product| product[:id] == shirt.prefixed_id }
      mug_answer = answer[:products].find { |product| product[:id] == mug.prefixed_id }
      expect(shirt_answer[:variants]).to eq([shirt_answer[:variants].first])
      expect(shirt_answer[:variants].first).to include(id: variant.prefixed_id, inputs: [{ id: variant.prefixed_id, match: 'exact' }])
      expect(mug_answer[:variants].first[:inputs]).to eq([{ id: mug.prefixed_id, match: 'featured' }])
    end

    it 'names the ids that match nothing it may show' do
      answer = tool('lookup_catalog').call(catalog: { ids: [shirt.prefixed_id, draft.prefixed_id, elsewhere.prefixed_id] })

      expect(product_ids(answer)).to eq([shirt.prefixed_id])
      expect(answer[:messages]).to contain_exactly(
        { type: 'info', code: 'not_found', content: draft.prefixed_id },
        { type: 'info', code: 'not_found', content: elsewhere.prefixed_id }
      )
    end

    it 'takes between 1 and 10 ids' do
      [[], Array.new(11) { |i| "prod_#{i}" }].each do |ids|
        expect(tool('lookup_catalog').call(catalog: { ids: ids }).dig(:messages, 0, :path)).to eq('$.catalog.ids')
      end
    end
  end

  describe 'a product\'s storefront link' do
    it 'is left out when the store has no storefront address' do
      expect(search(query: 'Linen')[:products].first).not_to have_key(:url)
    end

    context 'when the store sets its storefront address' do
      let(:store) { create(:store, preferred_storefront_url: 'https://shop.example.com') }

      it 'is the product\'s page there' do
        expected = "https://shop.example.com/products/#{shirt.slug}"

        expect(search(query: 'Linen')[:products].first[:url]).to eq(expected)
        expect(tool('get_product').call(catalog: { id: shirt.prefixed_id }).dig(:product, :url)).to eq(expected)
      end
    end
  end

  # An id comes from whoever holds the public key, and becomes a path in
  # this process. Whatever it holds, it is one segment of the tool's own
  # path, read with GET.
  describe 'an id that tries to reach another route' do
    let(:hostile_ids) do
      ['..', '../carts', '../../customers/me', 'a/../../carts', '%2e%2e/carts', '..%2Fcarts', '/api/v3/store/carts',
       'x?expand=variants', 'x#fragment', 'http://evil.test/x', "a\nb", ['a'], { 'id' => 'a' }]
    end

    def routed_requests
      requests = []
      subscriber = ActiveSupport::Notifications.subscribe('process_action.action_controller') do |*, payload|
        requests << [payload[:controller], payload[:action], payload[:method]]
      end
      yield
      requests
    ensure
      ActiveSupport::Notifications.unsubscribe(subscriber)
    end

    it 'reaches only the product route, as a GET' do
      requests = routed_requests do
        hostile_ids.each do |id|
          tool('get_product').call(catalog: { id: id })
          tool('lookup_catalog').call(catalog: { ids: [id] })
        end
      end

      expect(requests.uniq).to eq([['Spree::Api::V3::Store::ProductsController', 'show', 'GET']])
    end

    it 'encodes every character that could leave the segment' do
      entry = Spree::AgentTools::StoreResourceMap.fetch('products')

      expect(entry.path_for(:show, id: '../carts?x=1#y')).to eq('/api/v3/store/products/%2E%2E%2Fcarts%3Fx%3D1%23y')
      expect(entry.path_for(:show, id: ['a'])).to be_nil
      expect(entry.path_for(:show, id: ' ')).to be_nil
    end

    it 'still reads a category by a permalink with a slash in it' do
      child = create(:category, name: 'Linen', parent: category, taxonomy: category.taxonomy)

      expect(tool('get_category').call(id: child.permalink)['id']).to eq(child.prefixed_id)
    end
  end

  # The store's own access setting applies to an agent exactly as to a
  # storefront visitor without an account. Stubbed where the Store API reads
  # it, so the shared default store is left alone.
  describe 'a store that gates guests' do
    def gate(access)
      allow_any_instance_of(Spree::Channel).to receive(:resolved_storefront_access).and_return(access)
    end

    it 'reports a sign-in requirement rather than answering' do
      gate('login_required')

      expect(search.dig(:ucp, :status)).to eq('error')
      expect(tool('get_product').call(catalog: { id: shirt.slug }).dig(:ucp, :status)).to eq('error')
    end

    it 'leaves prices out when the store hides them' do
      gate('prices_hidden')

      expect(tool('get_product').call(catalog: { id: shirt.slug })[:product]).not_to have_key(:price_range)
      expect(search(query: 'Linen')[:products].first[:variants].first).not_to have_key(:price)
    end
  end

  describe 'the rest of the catalog' do
    it 'lists categories and reads one' do
      ids = tool('list_categories').call[:records].pluck('id')

      expect(ids).to include(category.prefixed_id)
      expect(tool('get_category').call(id: category.prefixed_id)['name']).to eq('Shirts')
    end

    # The description's example, checked against what the Store API does.
    it 'finds the roots of the category trees with the filter its description gives' do
      expect(Spree::AgentTools::Storefront::ListCategories.description).to include('{"depth_eq": 0} for the roots')

      root = category.taxonomy.root
      child = create(:category, name: 'Tops', taxonomy: root.taxonomy, parent: root)

      ids = tool('list_categories').call(filters: { 'depth_eq' => 0 })[:records].pluck('id')
      expect(ids).to include(root.prefixed_id)
      expect(ids).not_to include(child.prefixed_id)
    end

    it 'keeps a search the caller put in filters when asking for facets' do
      expect_any_instance_of(Spree::AgentTools::ApiDispatch).to receive(:call).
        with(hash_including(params: hash_including(q: { 'search' => 'Linen', 'price_gte' => '5' }))).and_call_original

      tool('get_product_filters').call(filters: { search: 'Linen', price_gte: '5' })
    end

    it 'lists the facets a search can use' do
      result = tool('get_product_filters').call(query: 'Linen')

      expect(result['filters']).to be_an(Array)
    end

    it 'reads the store, its policies and its markets' do
      policy = create(:policy, owner: store, name: 'Returns')

      expect(tool('get_store').call['name']).to eq(store.name)
      expect(tool('list_policies').call[:records].pluck('id')).to include(policy.prefixed_id)
      expect(tool('get_policy').call(id: policy.prefixed_id)['name']).to eq('Returns')
      expect(tool('list_markets').call[:records]).to be_an(Array)
    end

    # A page past the last one reachable is clamped back, so following it
    # would return the same page forever.
    it 'offers no next page past the last one a list can reach' do
      stub_const('Spree::AgentTools::Storefront::BaseTool::MAX_PAGE', 1)
      2.times { |i| create(:policy, owner: store, name: "Policy #{i}") }

      expect(tool('list_policies').call(limit: 1)).not_to have_key(:next_page)
    end

    it 'pages through policies and delivery methods past the first page' do
      3.times { |i| create(:policy, owner: store, name: "Policy #{i}") }
      3.times { create(:delivery_method, store: store) }

      %w[list_policies list_delivery_methods].each do |name|
        total = tool(name).call[:total]
        result = tool(name).call(limit: 2, page: 2)

        expect(total).to be >= 3
        expect(result).to include(page: 2, count: [total - 2, 2].min)
      end
    end

    it 'lists delivery methods and collections' do
      expect(tool('list_delivery_methods').call).to include(:records)
      expect(tool('list_collections').call).to include(:records)
    end
  end
end
