require 'spec_helper'

RSpec.describe Spree::RansackableAttributes do
  describe 'for the back office' do
    it 'allows every allowlisted association and attribute' do
      expect(Spree::Order.ransackable_associations).to include('customer', 'promotions')
      expect(Spree::Order.ransackable_attributes).to include('email')
      expect(Spree::Variant.ransackable_attributes).to include('cost_price')
    end

    it 'offers the shared defaults only where the model has them' do
      expect(Spree::CustomFieldDefinition.ransackable_attributes).not_to include('name', 'position')
      expect(Spree::CustomFieldDefinition.ransackable_attributes).to include('id', 'label', 'created_at')
      expect(Spree::Product.ransackable_attributes).to include('name')
      expect(Spree::Category.ransackable_attributes).to include('position')
    end
  end

  describe 'for the Store API' do
    it 'reaches only the associations a storefront filters by' do
      expect(Spree::Product.ransackable_associations(:store)).to match_array(%w[tags storefront_categories])
      expect(Spree::Order.ransackable_associations(:store)).to be_empty
    end

    it 'drops private attributes' do
      expect(Spree::Order.ransackable_attributes(:store)).not_to include('email', 'considered_risky')
      expect(Spree::Order.ransackable_attributes(:store)).to include('number')
      expect(Spree::Variant.ransackable_attributes(:store)).not_to include('cost_price')
      expect(Spree::StoreCredit.ransackable_attributes(:store)).not_to include('memo')
    end
  end

  describe 'for the Seller API' do
    it 'reaches no associations' do
      expect(Spree::Order.ransackable_associations(:seller)).to be_empty
      expect(Spree::Product.ransackable_associations(:seller)).to be_empty
    end

    it "drops the buyer's email and the searches that match on it" do
      expect(Spree::Order.ransackable_attributes(:seller)).not_to include('email')
      expect(Spree::Order.ransackable_scopes(:seller)).not_to include('search')
    end
  end

  describe '.search_by' do
    let(:store) { @default_store }

    it 'matches any declared attribute, partially and case-insensitively' do
      supplier = create(:supplier, store: store, name: 'Acme Supplies', contact_name: 'Jane Roe', email: 'orders@acme.test')
      other = create(:supplier, store: store, name: 'Globex', contact_name: 'John Doe', email: 'hello@globex.test')

      expect(Spree::Supplier.search('acme')).to contain_exactly(supplier)
      expect(Spree::Supplier.search('JANE')).to contain_exactly(supplier)
      expect(Spree::Supplier.search('')).to include(supplier, other)
    end

    it 'reaches through associations' do
      variant = create(:variant, sku: 'SEARCH-SKU-1')

      expect(Spree::StockLevel.search('search-sku')).to include(*variant.stock_levels)
    end

    it 'is offered to an audience only when it may filter on every searched attribute' do
      expect(Spree::StoreCredit.ransackable_scopes).to include('search')
      expect(Spree::StoreCredit.ransackable_scopes(:store)).not_to include('search')
      expect(Spree::StockLevel.ransackable_scopes(:store)).not_to include('search')
      expect(Spree::Collection.ransackable_scopes(:store)).to include('search')
    end
  end

  describe '.ransackable_scopes_skip_sanitize_args' do
    let(:store) { @default_store }

    it 'hands a search for a word Ransack reads as true or false to the scope as text' do
      truthy = create(:variant, sku: 'TRUE-100')
      falsy = create(:variant, sku: 'FALSE-100')

      expect(Spree::Variant.ransack(search: 'true').result).to contain_exactly(truthy)
      expect(Spree::Variant.ransack(search: 'false').result).to contain_exactly(falsy)
      expect(Spree::Variant.ransack(search: '1').result).to be_empty
      expect(truthy.prices).not_to be_empty
      expect(Spree::Price.ransack(search: 'true').result).to match_array(truthy.prices)
    end

    it 'does the same for a search declared with search_by' do
      supplier = create(:supplier, store: store, name: 'True Value')
      create(:supplier, store: store, name: 'Globex')

      expect(Spree::Supplier.ransack(search: 'true').result).to contain_exactly(supplier)
      expect(Spree::Supplier.ransack(search: 't').result).to contain_exactly(supplier)
    end

    it 'leaves flags to the cast, except those that read the value themselves' do
      expect(Spree::Order.ransackable_scopes_skip_sanitize_args).to include('search')
      expect(Spree::Order.ransackable_scopes_skip_sanitize_args).not_to include('complete')
      expect(Spree::Product.ransackable_scopes_skip_sanitize_args).to include('price_gte')
      expect(Spree::Product.ransackable_scopes_skip_sanitize_args).not_to include('in_stock')
      expect(Spree::StoreCredit.ransackable_scopes_skip_sanitize_args).to include('search', 'outstanding', 'from_gift_card')
    end

    it 'leaves a scope lambda declared without a type to the cast, since it may take no value' do
      model = Class.new(Spree::Supplier) do
        def self.name = 'Spree::Supplier'
        scope :flagged, -> { all }
        self.whitelisted_ransackable_scopes = %w[flagged]
      end

      expect(model.ransackable_scopes_skip_sanitize_args).not_to include('flagged')
      expect { model.ransack(flagged: 'true').result.to_a }.not_to raise_error
    end

    it 'reads a class method taking named options as taking a value' do
      model = Class.new(Spree::Supplier) do
        def self.name = 'Spree::Supplier'
        def self.named(term, **options) = where(name: term)
        self.whitelisted_ransackable_scopes = %w[named]
      end

      expect(model.ransackable_scopes_skip_sanitize_args).to include('named')
    end
  end

  describe 'association aliases' do
    it "filters a customer's orders through the store-scoped association" do
      order = create(:completed_order_with_totals, store: @default_store)
      create(:completed_order_with_totals, store: create(:store), customer: order.customer, number: 'R0THER')

      expect(Spree.customer_class.ransack(orders_number_eq: 'R0THER').result).to be_empty
      expect(Spree.customer_class.ransack(orders_number_eq: order.number).result).to eq([order.customer])
    end

    it 'keeps the association reachable from another table' do
      order = create(:completed_order_with_totals, store: @default_store)
      create(:completed_order_with_totals, store: @default_store)

      expect(Spree::Order.ransack(customer_orders_number_eq: order.number).result).to contain_exactly(order)
    end

    it 'reads the store-scoped association from another table too' do
      order = create(:completed_order_with_totals, store: @default_store)
      create(:completed_order_with_totals, store: create(:store), customer: order.customer, number: 'R0THER')

      expect(Spree::Order.ransack(customer_orders_number_eq: 'R0THER').result).to be_empty
    end
  end

  describe '.alias_associations' do
    let(:aliases) { { 'orders' => 'store_orders' } }

    it 'renames association prefixes in conditions, groups and sorts' do
      aliased = described_class.alias_associations(
        { 'orders_number_eq' => 'R1', 'email_or_orders_number_cont' => 'x', 'g' => [{ 'orders_total_gt' => '5' }],
          's' => ['orders_total desc', 'email asc'] },
        aliases
      )

      expect(aliased).to eq(
        'store_orders_number_eq' => 'R1', 'email_or_store_orders_number_cont' => 'x',
        'g' => [{ 'store_orders_total_gt' => '5' }], 's' => ['store_orders_total desc', 'email asc']
      )
    end

    it 'renames attribute names in hash sorts and structured conditions' do
      aliased = described_class.alias_associations(
        { 's' => { '0' => { 'name' => 'orders_total', 'dir' => 'desc' } },
          'c' => [{ 'a' => { '0' => { 'name' => 'orders_number' } }, 'p' => 'eq', 'v' => { '0' => { 'value' => 'orders_x' } } }] },
        aliases
      )

      expect(aliased).to eq(
        's' => { '0' => { 'name' => 'store_orders_total', 'dir' => 'desc' } },
        'c' => [{ 'a' => { '0' => { 'name' => 'store_orders_number' } }, 'p' => 'eq', 'v' => { '0' => { 'value' => 'orders_x' } } }]
      )
    end

    it 'leaves values and names that only contain the association alone' do
      expect(described_class.alias_associations({ 'email_cont' => 'orders_x', 'paid_orders_count_eq' => '1' }, aliases)).
        to eq('email_cont' => 'orders_x', 'paid_orders_count_eq' => '1')
    end
  end
end
