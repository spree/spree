require 'spec_helper'

# Core owns the map's structure; `spree_api` fills it. These register one entry
# by hand to check the gate the tools share, without the API engine.
RSpec.describe Spree::AgentTools::ResourceMap do
  use_record_fixtures

  let(:store) { @default_store }
  let(:admin) { spree_admin_users(:admin) }

  def context_holding(*keys)
    Spree::AgentTools::Context.new(store: store, user: admin, granted_scopes: keys)
  end

  after { described_class.reset! }

  describe 'an entry opened by any of several keys' do
    let!(:entry) do
      described_class.register(key: 'exports', model_name: 'Spree::Export', permission: nil,
                               serializer_name: 'Spree::Export',
                               access_permissions: %w[read_products read_orders],
                               api_paths: { index: '/api/v3/admin/exports',
                                            show: '/api/v3/admin/exports/:id',
                                            destroy: '/api/v3/admin/exports/:id' })
    end

    it 'is readable by a caller holding any one of them' do
      expect(entry.readable_by?(context_holding('read_orders'))).to be(true)
      expect(entry.readable_by?(context_holding('read_products'))).to be(true)
    end

    it 'refuses a caller holding none of them' do
      expect(entry.readable_by?(context_holding('read_customers'))).to be(false)
      expect(described_class.available_for(context_holding('read_customers'))).to be_empty
    end

    it 'names every key that opens it' do
      expect(entry.permission_keys).to eq(%w[read_products read_orders])
    end

    # Each generic tool asks the entry rather than the context, so they agree
    # on who may reach the resource.
    it 'is refused by the generic tools for a caller holding none of them' do
      context = context_holding('read_customers', 'write_customers')

      expect(Spree::AgentTools::GetResource.new(context).call(resource: 'exports', id: 'exp_1')[:error]).
        to eq('You do not have permission to read exports.')
      expect(Spree::AgentTools::SearchResources.new(context).call(resource: 'exports')[:error]).
        to eq('You do not have permission to read exports.')
      expect(Spree::AgentTools::DeleteResource.new(context).call(resource: 'exports', id: 'exp_1')[:error]).
        to eq('You do not have permission to change exports.')
    end
  end

  describe 'an entry with one key' do
    let!(:entry) do
      described_class.register(key: 'products', model_name: 'Spree::Product', permission: 'read_products',
                               serializer_name: 'Spree::Product')
    end

    it 'is readable by exactly that key' do
      expect(entry.readable_by?(context_holding('read_products'))).to be(true)
      expect(entry.readable_by?(context_holding('read_orders'))).to be(false)
      expect(entry.permission_keys).to eq(['read_products'])
    end
  end

  # Orders' and customers' timelines are both `activities`, served by two
  # controllers with different keys.
  describe 'an entry shared by controllers with different keys' do
    let(:base) { '/api/v3/admin' }
    let!(:entry) do
      described_class.register(key: 'activities', model_name: 'Spree::Activity', permission: 'read_customers',
                               serializer_name: 'Spree::Activity', api_paths: api_paths,
                               index_paths: ["#{base}/orders/:order_id/activities", "#{base}/customers/:customer_id/activities"],
                               parent_permissions: { 'orders' => 'read_orders', 'customers' => 'read_customers' })
    end
    let(:api_paths) { { index: "#{base}/orders/:order_id/activities" } }

    it "asks for the key of the parent's controller" do
      orders_only = context_holding('read_orders')

      expect(entry.readable_by?(orders_only, parent: 'orders')).to be(true)
      expect(entry.readable_by?(orders_only, parent: 'customers')).to be(false)
    end

    it 'is listed for a caller holding any parent key' do
      expect(entry.readable_by?(context_holding('read_orders'))).to be(true)
      expect(entry.readable_by?(context_holding('read_products'))).to be(false)
    end

    context 'when it is shown at the top level' do
      let(:api_paths) { { index: "#{base}/orders/:order_id/activities", show: "#{base}/activities/:id" } }

      # The top-level controller enforces the entry's own key, so holding
      # only a parent's key would pass here and be refused by the endpoint.
      it "asks a read of one record for the top-level controller's key" do
        expect(entry.readable_by?(context_holding('read_orders'), action: :show)).to be(false)
        expect(entry.readable_by?(context_holding('read_customers'), action: :show)).to be(true)
      end
    end
  end

  # A search given parent_id runs on the collection under that parent; the
  # shallowest path alone listed the whole store.
  describe 'listing under a parent' do
    let(:base) { '/api/v3/admin' }
    let(:context) { context_holding('read_products', 'read_orders') }

    def register(key, model_name, permission, index_paths)
      described_class.register(key: key, model_name: model_name, permission: permission,
                               serializer_name: model_name, api_paths: { index: index_paths.first },
                               index_paths: index_paths)
    end

    let!(:products) do
      register('products', 'Spree::Product', 'read_products',
               ["#{base}/products", "#{base}/categories/:category_id/products",
                "#{base}/collections/:collection_id/products"])
    end
    let!(:claims) { register('claims', 'Spree::Claim', 'read_orders', ["#{base}/claims", "#{base}/orders/:order_id/claims"]) }
    let!(:deliveries) do
      register('deliveries', 'Spree::Delivery', 'read_orders',
               ["#{base}/orders/:order_id/fulfillments/:fulfillment_id/deliveries"])
    end

    before do
      register('categories', 'Spree::Category', 'read_products', ["#{base}/categories"])
      register('collections', 'Spree::Collection', 'read_products', ["#{base}/collections"])
      register('orders', 'Spree::Order', 'read_orders', ["#{base}/orders"])
    end

    it 'names the parents a resource is listed under' do
      expect(products.index_parents.keys).to eq(%w[categories collections])
    end

    it "picks the parent's collection by the id's prefix" do
      expect(products.path_for(:index, parent_id: 'ctg_abc')).to eq("#{base}/categories/ctg_abc/products")
      expect(products.path_for(:index, parent_id: 'coll_abc')).to eq("#{base}/collections/coll_abc/products")
    end

    it 'lists the whole collection without a parent' do
      expect(products.path_for(:index)).to eq("#{base}/products")
    end

    it 'has no path under a parent of another kind' do
      expect(products.path_for(:index, parent_id: 'or_abc')).to be_nil
    end

    it 'uses the only parent there is, leaving the id to the endpoint' do
      expect(claims.path_for(:index, parent_id: 'or_abc')).to eq("#{base}/orders/or_abc/claims")
    end

    it 'leaves out a path one parent id cannot fill' do
      expect(deliveries.index_parents).to be_empty
    end

    it 'refuses a search under a parent the resource is not listed under' do
      result = Spree::AgentTools::SearchResources.new(context).call(resource: 'products', parent_id: 'or_abc')

      expect(result[:error]).to eq('products cannot be listed under or_abc. Pass the id of one of: categories, collections.')
      expect(result[:parents]).to eq(%w[categories collections])
    end

    it 'refuses a parent for a resource never listed under one' do
      result = Spree::AgentTools::SearchResources.new(context).call(resource: 'orders', parent_id: 'prod_abc')

      expect(result[:error]).to include('not listed under another record')
    end

    it 'keeps the nested refusal for a resource two levels deep' do
      result = Spree::AgentTools::SearchResources.new(context).call(resource: 'deliveries', parent_id: 'or_abc')

      expect(result[:error]).not_to include('cannot be listed under')
    end

    it 'is named by describe_resource' do
      described = Spree::AgentTools::DescribeResource.new(context).call(resource: 'products')[:resources].first

      expect(described[:listed_under]).to eq(%w[categories collections])
    end
  end
  # `spree_api` reads each resource's writable attributes from its OpenAPI
  # document; here a stand-in plays that part, so core's use of it is
  # checked without the API engine.
  describe 'what a write accepts' do
    let(:context) { context_holding('read_customers', 'write_customers') }
    let(:paths) do
      { create: '/api/v3/admin/customers/:customer_id/store_credits',
        update: '/api/v3/admin/customers/:customer_id/store_credits/:id' }
    end
    let(:row) { { 'properties' => { 'amount' => { 'type' => 'string' } }, 'required' => ['amount'] } }
    let(:schemas) do
      Module.new.tap do |schemas|
        update_path = paths[:update]
        row_schema = row
        schemas.define_singleton_method(:for) { |_key| {} }
        schemas.define_singleton_method(:resolve_schema) { |schema, *| schema }
        schemas.define_singleton_method(:at) do |api_paths|
          api_paths = Array(api_paths).to_h
          if api_paths.keys == [:update]
            api_paths[:update] == update_path ? { 'amount' => {}, 'memo' => {} } : {}
          else
            { 'amount' => {}, 'currency' => {}, 'memo' => {}, 'rows' => { 'type' => 'array', 'items' => row_schema } }
          end
        end
      end
    end
    let!(:entry) do
      described_class.register(key: 'store_credits', model_name: 'Spree::StoreCredit', permission: 'read_customers',
                               serializer_name: 'Spree::StoreCredit', write_permission: 'write_customers',
                               writable_attributes: %w[amount currency memo rows], api_paths: paths)
    end

    before { stub_const('Spree::Api::AgentWriteSchemas', schemas) }

    it 'checks an update against the update body' do
      expect(entry.writable_attribute_names).to eq(%w[amount currency memo rows])
      expect(entry.writable_attribute_names(:update)).to eq(%w[amount memo])
    end

    it 'refuses a field only a create accepts on update' do
      _, rejection = Spree::AgentTools::UpdateResource.new(context).
                     send(:body_for, entry, { 'currency' => 'EUR' }, :update)

      expect(rejection[:error]).to include('currency')
    end

    it 'describes the update fields where they differ' do
      described = Spree::AgentTools::DescribeResource.new(context).call(resource: 'store_credits')[:resources].first

      expect(described[:update_attributes]).to eq(%w[amount memo])
    end

    it 'shapes a list-valued attribute from the body at its write path' do
      expect(entry.nested_collection_shapes['rows']).to eq([{ 'name' => 'amount', 'type' => 'string', 'required' => true }])
    end
  end
end
