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

  describe 'search_products' do
    it 'finds active products of this store by words, and nothing else' do
      result = tool('search_products').call(query: 'Linen')

      expect(result[:records].pluck('id')).to eq([shirt.prefixed_id])
      expect(result).to include(total: 1, count: 1)
    end

    it 'browses a category' do
      result = tool('search_products').call(category_id: category.prefixed_id)

      expect(result[:records].pluck('id')).to eq([shirt.prefixed_id])
    end

    it 'browses a collection through its own endpoint' do
      collection = create(:collection, store: store, name: 'Kitchen')
      Spree::ProductCollection.create!(collection: collection, product: mug, source: 'manual')

      result = tool('search_products').call(collection_id: collection.prefixed_id)

      expect(result[:records].pluck('id')).to eq([mug.prefixed_id])
    end

    it 'returns a summary of each product unless asked for more' do
      record = tool('search_products').call(query: 'Linen')[:records].first

      expect(record.keys).to all(be_in(['id'] + Spree::AgentTools::Storefront::SearchProducts::DEFAULT_FIELDS))
      expect(tool('search_products').call(query: 'Linen', fields: ['description'])[:records].first).to have_key('description')
    end

    it 'never asks the Store API for more than a page holds' do
      expect_any_instance_of(Spree::AgentTools::ApiDispatch).to receive(:call).
        with(hash_including(params: hash_including(limit: 100))).and_call_original

      tool('search_products').call(limit: 5000)
    end

    it 'never asks for a page whose offset the database cannot hold' do
      expect_any_instance_of(Spree::AgentTools::ApiDispatch).to receive(:call).
        with(hash_including(params: hash_including(page: Spree::AgentTools::Storefront::BaseTool::MAX_PAGE))).and_call_original

      expect(tool('search_products').call(page: 10**20)[:records]).to eq([])
    end

    it 'refuses filters that are not an object' do
      expect { tool('search_products').call(filters: 'cheap') }.to raise_error(ArgumentError, /filters must be an object/)
    end

    # The Store API answers a filter it cannot apply with the Ruby
    # exception's own text; the model gets a plain sentence instead.
    it 'does not repeat an exception message for a filter the store cannot read' do
      result = tool('search_products').call(filters: { 'price_between' => 'cheap' })

      expect(result[:error]).to eq(Spree::AgentTools::Storefront::BaseTool::UNREADABLE_ARGUMENTS)
    end

    it 'names the next page' do
      result = tool('search_products').call(limit: 1)

      expect(result).to include(total: 2, count: 1, next_page: 2)
    end
  end

  describe 'get_product' do
    it 'reads a product by slug as the Store API serializes it' do
      result = tool('get_product').call(id: shirt.slug, expand: ['variants'])

      expect(result['id']).to eq(shirt.prefixed_id)
      expect(result).to have_key('variants')
      expect(result.to_json).not_to include('cost_price')
    end

    it 'prices it in a currency the store sells in' do
      germany = create(:country, iso: 'DE', name: 'Germany')
      create(:market, store: store, name: 'Europe', currency: 'EUR', countries: [germany])
      shirt.default_variant.set_price('EUR', 20)

      result = tool('get_product').call(id: shirt.prefixed_id, currency: 'EUR')

      expect(result.dig('price', 'currency')).to eq('EUR')
    end

    it 'cannot read a draft, or another store\'s product' do
      expect(tool('get_product').call(id: draft.prefixed_id)[:error]).to be_present
      expect(tool('get_product').call(id: elsewhere.prefixed_id)[:error]).to be_present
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
      requests = routed_requests { hostile_ids.each { |id| tool('get_product').call(id: id) } }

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
  # storefront visitor without an account.
  describe 'a store that gates guests' do
    it 'reports a sign-in requirement rather than answering' do
      store.update!(preferred_storefront_access: 'login_required')

      expect(tool('search_products').call[:error]).to be_present
      expect(tool('get_product').call(id: shirt.slug)[:error]).to be_present
    end

    it 'leaves prices out when the store hides them' do
      store.update!(preferred_storefront_access: 'prices_hidden')

      expect(tool('get_product').call(id: shirt.slug)['price']).to be_nil
      expect(tool('search_products').call(query: 'Linen')[:records].first['price']).to be_nil
    end
  end

  describe 'the rest of the catalog' do
    it 'lists categories and reads one' do
      ids = tool('list_categories').call[:records].pluck('id')

      expect(ids).to include(category.prefixed_id)
      expect(tool('get_category').call(id: category.prefixed_id)['name']).to eq('Shirts')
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

    it 'lists delivery methods and collections' do
      expect(tool('list_delivery_methods').call).to include(:records)
      expect(tool('list_collections').call).to include(:records)
    end
  end
end
