require 'spec_helper'

RSpec.describe Spree::RansackableAttributes do
  use_record_fixtures :catalog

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

  describe '.ransack' do
    it 'refuses a text match on a number, naming the filter' do
      expect { Spree::Price.ransack(amount_not_cont: '5') }.
        to raise_error(Spree::RansackableAttributes::InvalidFilter, /amount_not_cont/) { |error| expect(error.filter).to eq('amount_not_cont') }
    end

    it 'refuses one nested in an or-grouping' do
      expect { Spree::Price.ransack(g: [{ m: 'or', amount_start: '5', currency_eq: 'USD' }]) }.
        to raise_error(Spree::RansackableAttributes::InvalidFilter)
    end

    it 'refuses a text match on a date' do
      expect { Spree::Order.ransack(created_at_cont: '2026-01-01') }.to raise_error(Spree::RansackableAttributes::InvalidFilter)
    end

    it 'runs text matches on text, translated names and numbers compared as numbers', :aggregate_failures do
      expect { Spree::Price.ransack(currency_cont: 'US', amount_gt: '1').result.to_a }.not_to raise_error
      expect { Spree::Product.ransack(name_cont: 'shirt').result.to_a }.not_to raise_error
    end

    # Every `search` filter runs as `_cont` on the attributes it declares.
    it 'leaves every declared search filter runnable' do
      Spree::Base.descendants.select { |model| !model.abstract_class? && model.search_attributes.any? }.each do |model|
        expect { model.search('x').to_a }.not_to raise_error, "#{model.name}.search"
      end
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

  # A back-office caller whose permissions cover only some records.
  describe 'for a caller who may not read every model' do
    let(:audience) { Class.new { def may_filter?(model) = model != Spree::Order }.new }

    it 'offers nothing on a model the caller may not read' do
      expect(Spree::Order.ransackable_attributes(audience)).to be_empty
      expect(Spree::Order.ransackable_associations(audience)).to be_empty
      expect(Spree::GiftCard.ransackable_attributes(audience)).to include('code')
    end

    it 'ignores a filter and a sort that reach it through another model', :aggregate_failures do
      everything = Spree::GiftCard.ransack({}).result.to_sql

      [{ orders_email_start: 'a' }, { code_or_orders_email_cont: 'a' }, { s: 'orders_email asc' },
       { g: [{ orders_total_gteq: 1 }] }].each do |filter|
        expect(Spree::GiftCard.ransack(filter, auth_object: audience).result.to_sql).not_to include('spree_orders'), filter.inspect
      end
      expect(Spree::GiftCard.ransack({ orders_email_start: 'a' }, auth_object: audience).result.to_sql).to eq(everything)
      expect(Spree::GiftCard.ransack({ orders_email_start: 'a' }).result.to_sql).to include('spree_orders')
    end

    it 'tells when a search kept less of its query than the back office would', :aggregate_failures do
      narrowed = lambda do |query|
        Spree::RansackableAttributes.narrowed?(Spree::GiftCard.ransack(query, auth_object: audience), Spree::GiftCard.ransack(query), query.keys)
      end

      [{ orders_email_start: 'a' }, { code_or_orders_email_cont: 'a' }, { s: 'orders_email asc' },
       { g: [{ orders_total_gteq: 1 }] }].each do |query|
        expect(narrowed.call(query)).to be(true), query.inspect
      end
      # A scope's SQL can differ from one call to the next; what the search kept does not.
      expect(narrowed.call(code_cont: 'a', active: true, s: 'code asc')).to be(false)
    end
  end

  describe 'for a caller who may not filter on some attributes' do
    let(:audience) do
      Class.new do
        def may_filter?(_model) = true
        def may_filter_attribute?(_model, name) = name != 'cost_price'
      end.new
    end

    it 'offers every attribute but those', :aggregate_failures do
      expect(Spree::Variant.ransackable_attributes(audience)).to include('sku')
      expect(Spree::Variant.ransackable_attributes(audience)).not_to include('cost_price')
      expect(Spree::StockLevel.ransack({ variant_cost_price_gt: 1 }, auth_object: audience).base.conditions.select(&:valid?)).to be_empty
    end
  end

  describe '.ransack_path_to_many?' do
    it 'tells a path that repeats rows from one that does not' do
      %w[variants_sku variants_unknown default_variant_product_variants_sku].each do |path|
        expect(Spree::Product.ransack_path_to_many?(path)).to be(true), path
      end
      %w[name default_variant_sku seller_rating popularity].each do |path|
        expect(Spree::Product.ransack_path_to_many?(path)).to be(false), path
      end
    end
  end

  describe '.ransack_path_to_one?' do
    it 'holds only where every association on the way leads to one record' do
      expect(Spree::Order.ransack_path_to_one?('customer_email')).to be(true)
      expect(Spree::StockReservation.ransack_path_to_one?('order_customer_email')).to be(true)
      expect(Spree::Order.ransack_path_to_one?('email')).to be(false)
      expect(Spree::Product.ransack_path_to_one?('variants_sku')).to be(false)
    end
  end

  describe '.search_by' do
    let(:store) { @default_store }

    it 'matches any declared attribute, partially and case-insensitively' do
      supplier = Spree::Supplier.create!(
        phone: '555-0100',
        store: store,
        name: 'Acme Supplies',
        contact_name: 'Jane Roe',
        email: 'orders@acme.test'
      )
      other = Spree::Supplier.create!(
        phone: '555-0100',
        store: store,
        name: 'Globex',
        contact_name: 'John Doe',
        email: 'hello@globex.test'
      )

      expect(Spree::Supplier.search('acme')).to contain_exactly(supplier)
      expect(Spree::Supplier.search('JANE')).to contain_exactly(supplier)
      expect(Spree::Supplier.search('')).to include(supplier, other)
    end

    it 'passes boolean-looking text through Ransack as the text typed' do
      matching = Spree::Supplier.create!(
        contact_name: 'Dana Okafor',
        email: 'supplier3@example.com',
        phone: '555-0100',
        store: store,
        name: 'True North Trading'
      )
      other = Spree::Supplier.create!(
        contact_name: 'Dana Okafor',
        email: 'supplier4@example.com',
        phone: '555-0100',
        store: store,
        name: 'Globex'
      )

      expect(Spree::Supplier.ransack(search: 'true').result).to contain_exactly(matching)
      expect(Spree::Supplier.ransack(search: 'false').result).not_to include(matching, other)
    end

    it 'keeps the uncast list when a model adds two-state scopes of its own' do
      expect(Spree::StoreCredit.ransackable_scopes_skip_sanitize_args).to include('search', 'outstanding', 'from_gift_card')
      expect(Spree.customer_class.ransackable_scopes_skip_sanitize_args).to include('search', 'anonymized')
    end

    it 'reaches through associations' do
      variant = spree_variants(:large_mug).tap { |variant| variant.update!(sku: 'SEARCH-SKU-1') }

      expect(Spree::StockLevel.search('search-sku')).to include(*variant.stock_levels)
    end

    it 'is offered to an audience only when it may filter on every searched attribute' do
      expect(Spree::StoreCredit.ransackable_scopes).to include('search')
      expect(Spree::StoreCredit.ransackable_scopes(:store)).not_to include('search')
      expect(Spree::StockLevel.ransackable_scopes(:store)).not_to include('search')
      expect(Spree::Collection.ransackable_scopes(:store)).to include('search')
    end
  end

  # Written into the query digit by digit, a huge exponent takes all the memory.
  it 'keeps a decimal filter with a huge exponent short in the query', :aggregate_failures do
    %w[1e100000 -1e100000 1e-100000].each do |value|
      expect(Spree::Product.ransack(price_gteq: value).result.to_sql.length).to be < 1600
    end
    expect(Spree::RansackDecimalLimit.cap(BigDecimal('1e-100000'))).to be_positive
  end

  describe '.ransackable_scopes_skip_sanitize_args' do
    let(:store) { @default_store }

    it 'hands a search for a word Ransack reads as true or false to the scope as text' do
      truthy = spree_variants(:large_mug).tap { |variant| variant.update!(sku: 'TRUE-100') }
      falsy = spree_variants(:large_hoodie).tap { |variant| variant.update!(sku: 'FALSE-100') }

      expect(Spree::Variant.ransack(search: 'true').result).to contain_exactly(truthy)
      expect(Spree::Variant.ransack(search: 'false').result).to contain_exactly(falsy)
      expect(Spree::Variant.ransack(search: '1').result).to be_empty
      expect(truthy.prices).not_to be_empty
      expect(Spree::Price.ransack(search: 'true').result).to match_array(truthy.prices)
    end

    it 'does the same for a search declared with search_by' do
      supplier = Spree::Supplier.create!(
        contact_name: 'Dana Okafor',
        email: 'supplier5@example.com',
        phone: '555-0100',
        store: store,
        name: 'True Value'
      )
      Spree::Supplier.create!(
        contact_name: 'Dana Okafor',
        email: 'supplier6@example.com',
        phone: '555-0100',
        store: store,
        name: 'Globex'
      )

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
end
