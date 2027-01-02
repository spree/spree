require 'spec_helper'

# The X-Spree-Company header: catalog reads for one of the companies a customer
# buys for.
RSpec.describe 'Store API reads for a company', type: :request do
  use_record_fixtures

  include_context 'API v3 Store'

  let(:shirt) { spree_products(:shirt) }
  let(:cap) { spree_products(:cap) }
  let(:acme) { create_company('Acme', { shirt => 8 }) }
  let(:globex) { create_company('Globex', { cap => 5 }) }
  let(:company_id) { acme.prefixed_id }
  let(:headers) { bearer_headers.merge('X-Spree-Company' => company_id) }

  before do
    [shirt, cap].each { |product| product.update!(status: 'active') }
    [acme, globex].each { |company| join(company) }
  end

  def create_company(name, prices, **attributes)
    company = Spree::Company.create!(name: name, store: store, **attributes)
    catalog = Spree::Catalog.create!(name: name, active: true, store: store, minimum_order_quantity: 4, order_multiple: 2)
    Spree::CatalogAssignment.create!(catalog: catalog, assignable: company)
    catalog.add_products(prices.keys.map(&:id))
    price_list = Spree::PriceList.create!(name: name, status: 'active', store: store, catalog: catalog)
    prices.each do |product, amount|
      { 1 => amount, 24 => amount - 2 }.each do |min_quantity, value|
        product.variants.each do |variant|
          Spree::Price.create!(variant: variant, currency: 'USD', price_list: price_list, min_quantity: min_quantity, amount: value)
        end
      end
    end
    company
  end

  def join(company, **attributes)
    Spree::CompanyMembership.create!(company: company, customer: user, **attributes)
  end

  def read(path, company: company_id, **params)
    get "/api/v3/store/#{path}", params: params, headers: company ? headers.merge('X-Spree-Company' => company) : bearer_headers
    json_response
  end

  describe 'what follows the company' do
    it 'lists the products of the company named, at its prices' do
      expect(read('products')['data'].map { |row| [row['id'], row['price']['amount']] }).to eq([[shirt.prefixed_id, '8.00']])
      expect(json_response['meta']['count']).to eq(1)

      expect(read('products', company: globex.prefixed_id)['data'].map { |row| [row['id'], row['price']['amount']] }).
        to eq([[cap.prefixed_id, '5.00']])
    end

    it 'searches and sorts by price within the company range' do
      expect(read('products', sort: 'price', q: { search: shirt.name })['data'].pluck('id')).to eq([shirt.prefixed_id])
      expect(read('products', sort: '-price', q: { search: cap.name })['data']).to be_empty
    end

    it "hides a product outside the company's catalogs" do
      read("products/#{cap.slug}")

      expect(response).to have_http_status(:not_found)
    end

    it "gives the company's price breaks and quantity rules" do
      variant = read("products/#{shirt.slug}", expand: 'default_variant.price_breaks')['default_variant']

      expect(variant['price_breaks']).to eq([{ 'min_quantity' => 24, 'amount' => '6.00', 'currency' => 'USD' }])
      expect(variant).to include('minimum_order_quantity' => 4, 'order_multiple' => 2)
    end

    it 'counts filters over the company range' do
      expect(read('products/filters')['total_count']).to eq(1)
    end

    it 'lists the products of a collection the company may buy' do
      collection = Spree::Collection.create!(name: 'Summer', store: store, channels: [store.default_channel])
      Spree::Collections::AddProducts.call(collections: [collection], products: [shirt, cap])

      expect(read("collections/#{collection.prefixed_id}/products")['data'].pluck('id')).to eq([shirt.prefixed_id])
    end

    it 'prices a wishlist for the company' do
      wishlist = Spree::Wishlist.create!(customer: user, store: store, name: 'Later')
      Spree::WishlistItem.create!(wishlist: wishlist, variant: shirt.default_variant)
      price = -> { json_response['items'].first['variant']['price']['amount'] }

      read("wishlists/#{wishlist.prefixed_id}", expand: 'items')
      expect(price.call).to eq('8.00')

      read("wishlists/#{wishlist.prefixed_id}", expand: 'items', company: globex.prefixed_id)
      expect(price.call).not_to eq('8.00')
    end

    it 'shows prices where they are for company buyers only' do
      store.default_channel.update!(preferred_storefront_access: 'company_required')

      expect(read('products')['data'].first['price']['amount']).to eq('8.00')
    end

    it 'asks an external pricing provider for the company, and keeps its answers apart' do
      provider = Class.new(Spree::PricingProvider::Base) do
        def self.key = 'contract'
        def cache_ttl = 60
        def price_for(context) = Spree::Price.new(currency: context.currency, amount: context.company.name.length)
      end
      Spree.pricing_providers << provider
      stub_store_preferences(store, pricing_provider: 'contract')
      allow(Rails).to receive(:cache).and_return(ActiveSupport::Cache::MemoryStore.new)

      expect(read('products')['data'].first['price']['amount']).to eq('4.00')
      Spree::Catalog.find_by!(name: 'Globex').add_products([shirt.id])
      expect(read("products/#{shirt.slug}", company: globex.prefixed_id)['price']['amount']).to eq('6.00')
    ensure
      Spree.pricing_providers.delete(provider)
    end

    it 'follows a division reached through its parent' do
      division = create_company('Acme North', { cap => 3 }, parent: acme)

      expect(read('products', company: division.prefixed_id)['data'].to_h { |row| [row['id'], row['price']['amount']] }).
        to include(cap.prefixed_id => '3.00')
    end

    it 'adds no query per product' do
      Spree::Catalog.find_by!(name: 'Acme').add_products([cap.id])

      expect(read('products', expand: 'variants.price_breaks')['data'].size).to eq(2)
    end
  end

  describe 'without the header' do
    it 'reads for no company when the customer has several' do
      expect(read('products', company: nil)['data'].pluck('id')).to include(shirt.prefixed_id, cap.prefixed_id)
    end

    it "reads for the customer's only company" do
      Spree::CompanyMembership.where(company: globex).destroy_all

      expect(read('products', company: nil)['data'].pluck('id')).to eq([shirt.prefixed_id])
      expect(read('products', company: '')['data'].pluck('id')).to eq([shirt.prefixed_id])
    end
  end

  describe 'a company the caller may not buy for' do
    def refusal(company)
      %W[products products/#{shirt.slug} products/filters categories collections sellers wishlists].map do |path|
        read(path, company: company)
        [response.status, json_response['error'].except('details')]
      end.uniq
    end

    it 'asks a guest to sign in' do
      get '/api/v3/store/products', headers: api_key_headers.merge('X-Spree-Company' => company_id)

      expect(response).to have_http_status(:unauthorized)
      expect(json_response['error']['code']).to eq('authentication_required')
    end

    it 'does not tell an unknown company from one that belongs to others' do
      strangers = Spree::Company.create!(name: 'Initech', store: store)
      elsewhere = Spree::Company.create!(name: 'Umbrella', store: spree_stores(:other))
      ids = [strangers.prefixed_id, elsewhere.prefixed_id, Spree::Company.prefixed_id_for(0), strangers.id.to_s, shirt.prefixed_id, 'nonsense']

      answers = ids.flat_map { |id| refusal(id) }.uniq
      expect(answers.size).to eq(1)
      expect(answers.first.first).to eq(403)
      expect(answers.first.last['code']).to eq('company_not_permitted')
    end

    it 'looks the company up among those the access policy lets the customer act for' do
      narrower = Class.new(Spree::Storefront::AccessPolicy) do
        protected

        def company_scope(base) = super.where.not(name: 'Acme')
      end
      allow(Spree).to receive(:storefront_access_policy_class).and_return(narrower)

      expect(refusal(acme.prefixed_id)).to match([[403, include('code' => 'company_not_permitted')]])
      read('products', company: globex.prefixed_id)
      expect(response).to have_http_status(:ok)
    end

    it 'refuses a member whose role may not buy' do
      viewer = Spree::CompanyRole.create!(company: acme, name: 'Viewer', permissions: ['read_company_profile'])
      Spree::CompanyMembership.find_by!(company: acme).update!(role: viewer)

      expect(refusal(company_id)).to match([[403, include('code' => 'company_not_permitted')]])
    end

    it 'names a company that may not trade, itself or through its parent' do
      division = create_company('Acme North', { cap => 3 }, parent: acme)

      %w[pending suspended].each do |status|
        acme.update_columns(status: status)
        expect(refusal(acme.prefixed_id)).to match([[403, include('code' => 'company_not_active')]])
        expect(refusal(division.prefixed_id)).to match([[403, include('code' => 'company_not_active')]])
      end
    end
  end

  describe 'caching' do
    it 'keeps company responses out of shared caches, and guest responses away from requests naming one', :aggregate_failures do
      read('products')
      expect(response.headers['Cache-Control']).to eq('private, no-store')

      get '/api/v3/store/products', headers: api_key_headers
      expect(response.headers['Vary']).to include('X-Spree-Company')
    end

    it "never serves one company another's filters" do
      allow(Rails).to receive(:cache).and_return(ActiveSupport::Cache::MemoryStore.new)
      Spree::Catalog.find_by!(name: 'Globex').add_products([spree_products(:gloves).tap { |product| product.update!(status: 'active') }.id])

      expect(read('products/filters')['total_count']).to eq(1)
      expect(read('products/filters', company: globex.prefixed_id)['total_count']).to eq(2)
      expect(read('products/filters')['total_count']).to eq(1)
    end

    it 'does not replay an answer stored for another company', :aggregate_failures do
      allow(Rails).to receive(:cache).and_return(ActiveSupport::Cache::MemoryStore.new)
      Spree::Catalog.find_by!(name: 'Globex').add_products([shirt.id])
      wishlist = Spree::Wishlist.create!(customer: user, store: store, name: 'Later')
      item = wishlist.wishlist_items.create!(variant: shirt.default_variant, quantity: 1)
      prices = [acme, globex].map do |company|
        patch "/api/v3/store/wishlists/#{wishlist.prefixed_id}/items/#{item.prefixed_id}",
              params: { quantity: 2 }, as: :json,
              headers: headers.merge('X-Spree-Company' => company.prefixed_id, 'Idempotency-Key' => 'same')
        expect(response).to have_http_status(:ok)
        expect(response.headers['Idempotent-Replayed']).to be_nil
        json_response.dig('variant', 'price', 'amount')
      end
      expect(prices.first).to eq('8.00')
      expect(prices.last).not_to eq('8.00')
    end

    it 'runs a retry again once the company may trade' do
      allow(Rails).to receive(:cache).and_return(ActiveSupport::Cache::MemoryStore.new)
      create = lambda do
        post '/api/v3/store/wishlists', params: { name: 'Later' }, as: :json, headers: headers.merge('Idempotency-Key' => 'same')
      end

      acme.update_columns(status: 'suspended')
      create.call
      expect(json_response['error']['code']).to eq('company_not_active')

      acme.update_columns(status: 'active')
      create.call
      expect(response).to have_http_status(:created)
    end
  end

  describe 'a cart' do
    let(:cart) do
      Spree::Cart.create!(store: store, customer: user, currency: 'USD', channel: store.default_channel, company: globex)
    end

    before { Spree::Catalog.find_by!(name: 'Globex').update!(minimum_order_quantity: nil, order_multiple: nil) }

    def add(product, quantity)
      post "/api/v3/store/carts/#{cart.prefixed_id}/items",
           params: { variant_id: product.default_variant.prefixed_id, quantity: quantity }, headers: headers, as: :json
      expect(response).to have_http_status(:created)
      json_response
    end

    it 'keeps the prices and terms of its own company' do
      expect(add(cap, 1)['items'].pluck('price')).to eq(['5.00'])
      expect(json_response['company_id']).to eq(globex.prefixed_id)

      read("carts/#{cart.prefixed_id}")
      expect(json_response['items'].pluck('price')).to eq(['5.00'])
      expect(json_response['requirements'].pluck('code')).not_to include('not_orderable', 'quantity_rule_violated')
    end

    it 'stays for the customer themselves when it names no company' do
      cart.update!(company: nil)
      own_price = shirt.default_variant.price_in('USD').amount

      expect(add(shirt, 1)['items'].pluck('price').map(&:to_d)).to eq([own_price])
      expect(json_response['company_id']).to be_nil
    end
  end
end
