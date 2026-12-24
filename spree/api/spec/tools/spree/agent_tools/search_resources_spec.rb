require 'spec_helper'

RSpec.describe Spree::AgentTools::SearchResources do
  use_record_fixtures

  subject(:tool) { described_class.new(context) }

  let(:store) { @default_store }
  let(:admin) { spree_admin_users(:admin) }
  let(:context) do
    Spree::AgentTools::Context.new(store: store, user: admin, ability: ability,
                                   request_headers: agent_headers_for(admin))
  end
  let(:ability) { full_ability_for(admin) }

  def create_claim(order, **attributes)
    line_item = order.line_items.first
    Spree::Claim.create!(
      order: order, store: store,
      claim_line_items: [Spree::ClaimLineItem.new(line_item: line_item, variant: line_item.variant, quantity: 1, refund_amount: line_item.price)],
      **attributes
    )
  end

  def create_order_change(order)
    line_item = order.line_items.first
    Spree::OrderChange.create!(order: order, status: 'requested', requested_at: Time.current).tap do |change|
      Spree::OrderChangeAction.create!(order_change: change, kind: 'update_item', line_item: line_item, quantity: line_item.quantity + 1)
    end
  end

  # A real ability rather than a double: the tools now call `accessible_by`,
  # which needs CanCanCan's actual machinery. `admin` here is a full admin, so
  # this grants everything — record-level narrowing is exercised in
  # spec/authorization_spec.rb.
  def full_ability_for(user)
    Class.new do
      include CanCan::Ability

      def initialize
        can :manage, :all
      end

      def permission_keys
        Spree.permissions.catalog_keys
      end
    end.new
  end

  let!(:products) { Array.new(3) { Spree::Product.create!(name: "Product #{SecureRandom.hex(3)}", sku: "PRODUCT-#{SecureRandom.hex(3)}", prices: [{ currency: 'USD', amount: 19.99 }], store: store, status: 'active') } }

  # Leaves only these products in the store.
  before { Spree::Product.where.not(id: products).update_all(store_id: spree_stores(:other).id) }

  describe 'counts' do
    it 'reports how many matched, not how many were returned' do
      result = tool.call(resource: 'products', limit: 2)

      # The assistant is asked to state this number; the page size would have
      # it answer "2 products" for a store holding three.
      expect(result[:total]).to eq(3)
      expect(result[:count]).to eq(2)
      expect(result[:records].size).to eq(2)
    end
  end

  describe 'pagination' do
    it 'returns more than 25 records when asked for them' do
      Array.new(27) { Spree::Product.create!(name: "Product #{SecureRandom.hex(3)}", sku: "PRODUCT-#{SecureRandom.hex(3)}", prices: [{ currency: 'USD', amount: 19.99 }], store: store, status: 'active') }

      result = tool.call(resource: 'products', limit: 100)

      expect(result[:total]).to eq(30)
      expect(result[:records].size).to eq(30)
      expect(result[:next_page]).to be_nil
    end

    it 'names the next page and reaches the records past the first one' do
      first = tool.call(resource: 'products', limit: 2)
      expect(first).to include(page: 1, pages: 2, next_page: 2)

      second = tool.call(resource: 'products', limit: 2, page: first[:next_page])
      expect(second[:records].size).to eq(1)
      expect(second[:next_page]).to be_nil
      expect(second[:records].pluck(:id)).not_to include(*first[:records].pluck(:id))
    end
  end

  describe 'a page past the last one' do
    it 'returns no records rather than an error' do
      result = tool.call(resource: 'products', limit: 2, page: 5)

      expect(result[:error]).to be_nil
      expect(result[:records]).to be_empty
      expect(result[:next_page]).to be_nil
    end
  end

  describe 'sorting' do
    before do
      products.each_with_index { |product, index| product.update_columns(created_at: index.days.ago) }
    end

    it 'sorts descending whether written as -field or field desc' do
      newest = products.first.prefixed_id

      expect(tool.call(resource: 'products', sort: '-created_at', limit: 1)[:records].first[:id]).to eq(newest)
      expect(tool.call(resource: 'products', sort: 'created_at desc', limit: 1)[:records].first[:id]).to eq(newest)
      expect(tool.call(resource: 'products', sort: 'created_at', limit: 1)[:records].first[:id]).to eq(products.last.prefixed_id)
    end
  end

  describe 'stock levels' do
    it 'carries the quantity and location on each row' do
      stock_level = products.first.default_variant.stock_levels.first
      stock_level.set_count_on_hand(42)

      result = tool.call(resource: 'stock_levels', filters: { 'count_on_hand_gteq' => 40 })
      record = result[:records].find { |r| r[:id] == stock_level.prefixed_id }

      expect(record[:title]).to eq(products.first.name)
      expect(record[:details]).to include('count_on_hand' => 42, 'stock_location_name' => stock_level.stock_location.name)
    end
  end

  describe 'records' do
    it 'carries a title and a dashboard path for each row' do
      record = tool.call(resource: 'products', limit: 1)[:records].first

      expect(record[:id]).to start_with('prod_')
      expect(record[:title]).to be_present
      expect(record[:path]).to match(%r{\A/products/prod_})
    end
  end

  describe 'filters' do
    it 'accepts a named scope' do
      result = tool.call(resource: 'products', filters: { 'in_stock' => true })

      expect(result[:error]).to be_nil
      expect(result[:total]).to eq(store.products.in_stock.count)
    end

    it 'refuses an invented filter instead of silently ignoring it' do
      # Ransack drops unknown conditions, so without this the search widens to
      # everything and the result reads as a match.
      result = tool.call(resource: 'products', filters: { 'imaginary_field_eq' => 'x' })

      expect(result[:error]).to include('imaginary_field_eq')
      expect(result[:filterable_fields]).to include('name')
      expect(result[:records]).to be_nil
    end
  end

  # parent_id used to be dropped for a resource also listed at the top
  # level, so every claim in the store was reported as one order's.
  describe 'under a parent' do
    it "lists only the order's claims" do
      claim = create_claim(spree_orders(:shipped))
      create_claim(spree_orders(:other_shipped), status: 'approved', approved_at: Time.current)

      result = tool.call(resource: 'claims', parent_id: claim.order.prefixed_id)

      expect(result[:total]).to eq(1)
      expect(result[:records].pluck(:id)).to eq([claim.prefixed_id])
    end

    it "lists only the category's products" do
      category = Spree::Category.create!(name: 'Category 1', store: store)
      Spree::ProductCategory.create!(category: category, product: products.first, position: 1)

      result = tool.call(resource: 'products', parent_id: category.prefixed_id)

      expect(result[:total]).to eq(1)
      expect(result[:records].pluck(:id)).to eq([products.first.prefixed_id])
    end

    it "counts pages for the collection's products" do
      collection = Spree::Collection.create!(name: 'Collection 1', store: store)
      products.first(2).each do |product|
        Spree::ProductCollection.create!(
          source: 'manual',
          collection: collection,
          product: product
        )
      end

      result = tool.call(resource: 'products', parent_id: collection.prefixed_id, limit: 1, page: 2)

      expect(result).to include(total: 2, pages: 2, count: 1)
      expect(products.first(2).map(&:prefixed_id)).to include(result[:records].first[:id])
    end

    it "lists only the product's variants" do
      product = products.last
      Array.new(2) { Spree::Variant.create!(sku: "SKU-#{SecureRandom.hex(3)}", prices: [{ currency: 'USD', amount: 19.99 }], product: product) }
      Spree::Variant.create!(sku: 'SKU-2', prices: [{ currency: 'USD', amount: 19.99 }], product: products.first)

      result = tool.call(resource: 'variants', parent_id: product.prefixed_id)

      expected = product.reload.variants.map(&:prefixed_id)
      expect(result[:total]).to eq(expected.size)
      expect(result[:records].pluck(:id)).to match_array(expected)
    end

    it 'refuses a parent the resource is not listed under' do
      result = tool.call(resource: 'products', parent_id: spree_orders(:shipped).prefixed_id)

      expect(result[:error]).to include('cannot be listed under')
      expect(result[:parents]).to include('categories', 'collections')
    end

    it 'is named by describe_resource' do
      described = Spree::AgentTools::DescribeResource.new(context).call(resource: 'products')[:resources].first

      expect(described[:listed_under]).to include('categories', 'collections', 'catalogs', 'price_lists')
    end

    it 'keeps the nested refusal for a resource listed only two levels deep' do
      result = tool.call(resource: 'deliveries', parent_id: spree_orders(:shipped).prefixed_id)

      expect(result[:error]).not_to include('cannot be listed under')
      expect(Spree::AgentTools::ResourceMap.find('deliveries').index_parents).to be_empty
    end

    it 'refuses a parent for a resource never listed under one' do
      result = tool.call(resource: 'orders', parent_id: products.first.prefixed_id)

      expect(result[:error]).to include('not listed under another record')
    end
  end

  # Merchants ask for an order's changes and timeline by its number.
  describe "an order's history" do
    let(:order) { spree_orders(:placed) }

    it "lists the order's changes given its number" do
      change = create_order_change(order)
      create_order_change(spree_orders(:other_placed))

      result = tool.call(resource: 'order_changes', parent_id: order.number.downcase)

      expect(result[:records].pluck(:id)).to eq([change.prefixed_id])
    end

    it "lists the order's timeline given its number" do
      comment = Spree::Activity.create!(
        kind: 'comment',
        category: 'comments',
        body: 'Customer asked to hold the parcel until Monday.',
        subject: order
      )
      Spree::Activity.create!(
        kind: 'comment',
        category: 'comments',
        body: 'Customer asked to hold the parcel until Monday.',
        subject: spree_orders(:other_placed)
      )

      result = tool.call(resource: 'activities', parent_id: order.number)

      expect(result[:error]).to be_nil
      expect(result[:records].pluck(:id)).to include(comment.prefixed_id)
      expect(result[:records].map { |record| Spree::Activity.find_by_prefix_id(record[:id]).subject }.uniq).to eq([order])
    end

    # A row of ids answered nothing, and activities have no single-record read.
    it "carries each timeline entry's content" do
      comment = Spree::Activity.create!(kind: 'comment', category: 'comments', subject: order, body: 'Parcel delayed')

      row = tool.call(resource: 'activities', parent_id: order.number)[:records].find { |record| record[:id] == comment.prefixed_id }

      expect(row[:details]).to include('kind' => 'comment', 'body' => 'Parcel delayed')
      expect(row[:details]['created_at']).to be_present
    end

    it 'carries what each change did' do
      change = create_order_change(order)

      row = tool.call(resource: 'order_changes', parent_id: order.number)[:records].first

      expect(row[:id]).to eq(change.prefixed_id)
      expect(row[:details]['actions'].pluck('kind')).to eq(['update_item'])
    end

    # The endpoint is store-scoped too, so an empty result alone would not
    # show a leak: the number must never become the other store's order id.
    it "does not resolve another store's order number" do
      other = spree_orders(:other_placed).tap { |order| order.update_columns(store_id: spree_stores(:other).id) }
      create_order_change(other)
      Spree::Activity.create!(
        kind: 'comment',
        category: 'comments',
        body: 'Customer asked to hold the parcel until Monday.',
        subject: other
      )

      expect(tool.send(:resolve_reference, 'orders', other.number)).to eq(other.number)
      expect(tool.call(resource: 'order_changes', parent_id: other.number)[:records]).to be_blank
      expect(tool.call(resource: 'activities', parent_id: other.number)[:records]).to be_blank
    end

    context 'with only read_orders' do
      let(:ability) { ability_holding(%w[read_orders]) }

      # Customers' activities won the collision for the whole key, so an
      # order grant was refused its own orders' timelines.
      it "reads the order's timeline" do
        expect(tool.call(resource: 'activities', parent_id: order.prefixed_id)[:error]).to be_nil
      end
    end

    context 'with only read_customers' do
      let(:ability) { ability_holding(%w[read_customers]) }

      it "refuses the order's timeline the endpoint would refuse" do
        expect(tool.call(resource: 'activities', parent_id: order.prefixed_id)[:error]).to include('permission')
      end

      it "reads a customer's timeline" do
        customer = spree_customers(:jane)

        expect(tool.call(resource: 'activities', parent_id: customer.prefixed_id)[:error]).to be_nil
      end

      it "reads a customer's timeline given their email" do
        customer = spree_customers(:ana)
        comment = Spree::Activity.create!(
          kind: 'comment',
          category: 'comments',
          body: 'Customer asked to hold the parcel until Monday.',
          subject: customer
        )

        result = tool.call(resource: 'activities', parent_id: 'ana@example.com')

        expect(result[:records].pluck(:id)).to eq([comment.prefixed_id])
      end
    end

    def ability_holding(keys)
      Class.new do
        include CanCan::Ability

        define_method(:initialize) { can(:manage, :all) }
        define_method(:permission_keys) { keys }
      end.new
    end
  end

  describe 'store scoping' do
    let(:other_store) do
      Spree::Store.create!(
        name: 'Other Store 2',
        url: 'other2.example.com',
        mail_from_address: 'no-reply@example.com',
        default_currency: 'USD',
        supported_currencies: 'USD,EUR,GBP',
        code: "other-#{SecureRandom.hex(4)}"
      )
    end

    it 'never reaches another store\'s records' do
      Spree::Product.create!(
        sku: 'PRODUCT-3',
        status: 'active',
        prices: [{ currency: 'USD', amount: 19.99 }],
        store: other_store,
        name: 'Not Yours'
      )

      titles = tool.call(resource: 'products', limit: 25)[:records].map { |r| r[:title] }

      expect(titles).not_to include('Not Yours')
    end
  end

  describe 'permissions' do
    # Can read products but holds no order permission — the tool must refuse
    # the resource before it ever builds a query.
    let(:ability) do
      Class.new do
        include CanCan::Ability
        def initialize = can(:manage, :all)
        def permission_keys = %w[read_products]
      end.new
    end

    it 'refuses a resource the admin may not read' do
      result = tool.call(resource: 'orders')

      expect(result[:error]).to include('permission')
    end
  end
end

RSpec.describe Spree::AgentTools::SearchResources, 'filter validation' do
  use_record_fixtures

  subject(:tool) { described_class.new(context) }

  let(:store) { @default_store }
  let(:admin) { spree_admin_users(:admin) }
  let(:context) do
    Spree::AgentTools::Context.new(store: store, user: admin, ability: ability,
                                   request_headers: agent_headers_for(admin))
  end
  let(:ability) do
    Class.new do
      include CanCan::Ability
      def initialize = can(:manage, :all)
      def permission_keys = Spree.permissions.catalog_keys
    end.new
  end

  let!(:products) { Array.new(3) { Spree::Product.create!(name: "Product #{SecureRandom.hex(3)}", sku: "PRODUCT-#{SecureRandom.hex(3)}", prices: [{ currency: 'USD', amount: 19.99 }], store: store, status: 'active') } }

  # Ransack runs with `ignore_unknown_conditions` on, so a key it cannot parse
  # is dropped and the search returns everything — which the assistant then
  # reports as the answer. Checking only the attribute half let this through.
  it 'refuses a real attribute with an invented predicate' do
    result = tool.call(resource: 'products', filters: { 'status_notarealpredicate' => 'x' })

    expect(result[:error]).to include('status_notarealpredicate')
    expect(result[:total]).to be_nil
  end

  it 'still accepts every real predicate' do
    %w[name_cont status_eq created_at_gteq].each do |key|
      result = tool.call(resource: 'products', filters: { key => 'active' })

      expect(result[:error]).to be_nil, "#{key} was rejected: #{result[:error]}"
    end
  end

  it 'accepts a bare attribute, which Ransack reads as eq' do
    expect(tool.call(resource: 'products', filters: { 'status' => 'active' })[:error]).to be_nil
  end

  it 'keeps `false` as a filter value rather than discarding it' do
    # `compact_blank` threw this away, so the search silently returned
    # everything instead of filtering.
    result = tool.call(resource: 'products', filters: { 'out_of_stock' => false })

    expect(result[:error]).to be_nil
    expect(result[:total]).to eq(store.products.out_of_stock(false).count)
  end
end
