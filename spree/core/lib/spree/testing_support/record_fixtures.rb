require 'active_record/fixtures'
require 'spree/testing_support/default_store'
require 'spree/testing_support/record_helpers'

module Spree
  module TestingSupport
    # Rails fixtures for the gems' specs, one spec file at a time.
    #
    #   describe Spree::LineItem, type: :model do
    #     use_record_fixtures
    #
    #     let(:order) { spree_orders(:draft) }
    #
    # The rows live in record_fixtures/spree, next to this file, and are inserted
    # once, before the spec file's first example; each example then runs in its own
    # transaction. Rails leaves fixture rows in the database for good, and specs
    # that count records expect none but the default store's, so they are removed
    # after the file.
    #
    # `use_record_fixtures :catalog` loads products, stock, customers and addresses
    # without any order, cart, delivery or payment method, for specs that count or
    # search those. A nested group can ask for all of them on top of that.
    module RecordFixtures
      PATH = File.expand_path('record_fixtures', __dir__)
      SETS = Dir.chdir(PATH) { Dir['spree/*.yml'] }.map { |file| file.delete_suffix('.yml') }.sort.freeze
      CATALOG_SETS = %w[
        addresses customers option_types option_value_variants option_values prices
        product_publications products stock_levels stock_locations tax_categories variants
        admin_users channels delivery_origin_groups delivery_profiles market_countries markets
        order_routing_rules policies role_users roles sellers stores
      ].map { |name| "spree/#{name}" }.freeze

      # Products with a single variant. The lamp and the chair are in stock at the
      # shop; the others are out of stock at the warehouse, and backorderable.
      PRODUCTS = %w[shirt cap belt scarf gloves boots tee vest coat socks apron tote lamp chair].freeze
      # Products with a second variant, large_mug etc.
      SIZED_PRODUCTS = %w[mug poster hoodie jacket blanket].freeze

      # Every order and cart has a buyer, addresses and (but for the empty ones) a
      # product of its own, named after it: spree_orders(:draft) is bought by
      # spree_customers(:draft_buyer) and holds spree_products(:draft_goods). The
      # carts' names end in _cart wherever they share a table with the orders'.
      PLACED_ORDERS = %w[placed other_placed third_placed].freeze
      PAID_ORDERS = %w[ready_to_ship other_ready_to_ship shipped other_shipped].freeze
      # Orders with two lines in one fulfillment, <order>_first and <order>_second.
      PAIR_ORDERS = %w[draft_pair placed_pair ready_to_ship_pair shipped_pair].freeze
      PACKED_ORDERS = ['draft', 'other_draft', *PLACED_ORDERS, *PAID_ORDERS].freeze
      UNPACKED_ORDERS = %w[unpacked other_unpacked].freeze
      EMPTY_ORDERS = %w[empty other_empty third_empty empty_parcel].freeze
      CHECKOUT_CARTS = %w[ready_for_delivery ready_to_complete].freeze
      FILLED_CARTS = ['filled', 'other_filled', *CHECKOUT_CARTS].freeze

      GOODS = [
        *PACKED_ORDERS, *UNPACKED_ORDERS,
        *PAIR_ORDERS.flat_map { |order| ["#{order}_first", "#{order}_second"] },
        *FILLED_CARTS.map { |cart| "#{cart}_cart" }
      ].map { |owner| "#{owner}_goods" }.freeze

      # What the products made for orders and carts are called, in the order of GOODS.
      GOODS_NAMES = %w[
        Colander Trivet Coaster Ladle Whisk Corkscrew Decanter Saucer Doormat Footstool Bookend Birdhouse
        Hammock Pillowcase Quilt Bedspread Tablecloth Napkin Placemat Candlestick Planter Trellis Thermos
      ].freeze

      # The label as a shopper would read it: shirt is "Shirt", the goods have names of their own.
      def self.product_name(label)
        position = GOODS.index(label)
        position ? GOODS_NAMES.fetch(position) : label.titleize
      end

      # A reference number that looks like a real one and never changes.
      def self.number_for(prefix, label)
        "#{prefix}#{ActiveRecord::FixtureSet.identify(label).to_s.rjust(9, '0').last(9)}"
      end

      # A street of its own for every address, which never changes either.
      def self.street_for(label)
        "#{(ActiveRecord::FixtureSet.identify(label) % 9000) + 1} Lovely Street"
      end

      # The YAML is read once per default store, whose ids the rows hold; each spec
      # file only inserts the rows.
      def self.tables
        @tables ||= SETS.to_h do |name|
          set = ActiveRecord::FixtureSet.new(nil, name, name.camelize.singularize, File.join(PATH, name))
          [name, set]
        end
      end

      # Rows read before the suite froze or moved the clock hold the wrong dates.
      def self.forget_tables
        @tables = nil
      end

      # The rows have fixed ids, so nothing already in the tables is touched: the
      # default store and what came with it stay where they are.
      def self.insert(names)
        store_id = DefaultStore.find_or_create_default_store.id
        @tables = nil unless @tables_store_id == store_id
        @tables_store_id = store_id

        rows = names.map { |name| tables.fetch(name).table_rows }
        rows = rows.reduce({}) { |all, set| all.merge(set) { |_, a, b| a + b } }
        connection.insert_fixtures_set(rows)
        advance_sequences(rows.keys)
      end

      # PostgreSQL does not count rows inserted with an id of their own, so the
      # next record would get a lower id than the fixtures and Model.last would
      # find one of those. SQLite and MySQL go on from the highest id by themselves.
      # The fixtures' ids never change, so once per table is enough.
      def self.advance_sequences(table_names)
        return unless connection.respond_to?(:reset_pk_sequence!)

        @advanced_tables ||= []
        (table_names - @advanced_tables).each { |table| connection.reset_pk_sequence!(table) }
        @advanced_tables |= table_names
      end

      def self.delete(names)
        connection.disable_referential_integrity do
          names.each do |name|
            set = tables.fetch(name)
            ids = set.fixtures.keys.map { |label| ActiveRecord::FixtureSet.identify(label) }
            set.model_class.unscoped.where(set.model_class.primary_key => ids).delete_all
          end
        end
      end

      def self.connection
        ActiveRecord::Base.connection
      end

      # spree_orders(:draft), several at once with spree_orders(:draft, :placed), or
      # every one of them with spree_orders, as in Rails.
      module Accessors
        SETS.each do |name|
          define_method(name.tr('/', '_')) do |*labels|
            @record_fixtures ||= {}
            single = labels.one?
            labels = RecordFixtures.tables.fetch(name).fixtures.keys if labels.empty?
            records = labels.map do |label|
              label = label.to_s
              @record_fixtures[[name, label]] ||= begin
                set = RecordFixtures.tables.fetch(name)
                raise ArgumentError, "No fixture named #{label} in #{name}.yml" unless set.fixtures.key?(label)

                set.model_class.unscoped.find(ActiveRecord::FixtureSet.identify(label))
              end
            end
            single ? records.first : records
          end
        end
      end

      # A file from core's spec/fixtures, in the form an attachment is assigned:
      #   Spree::Media.create!(attachment: attachable_fixture('thinking-cat.jpg'))
      module Files
        def attachable_fixture(name)
          { io: Spree::Core::Engine.root.join('spec', 'fixtures', name).open, filename: name }
        end
      end

      def use_record_fixtures(group = :all)
        names = group == :catalog ? CATALOG_SETS : SETS
        loaded = metadata[:record_fixtures] || []
        missing = names - loaded # by an outer group
        return if missing.empty?

        include Accessors

        metadata[:record_fixtures] = loaded + missing
        file_group = self
        before(:context) { RecordFixtures.insert(missing) if instance_of?(file_group) }
        # Runs for nested groups as well, which still need the rows.
        after(:context) { RecordFixtures.delete(missing) if instance_of?(file_group) }
      end

      # For a group whose examples need the tables to themselves: takes the fixture
      # rows away inside each example's transaction, which puts them back.
      def without_record_fixtures
        before { RecordFixtures.delete(self.class.metadata[:record_fixtures]) }
      end
    end
  end
end

RSpec.configure do |config|
  config.extend Spree::TestingSupport::RecordFixtures
  config.include Spree::TestingSupport::RecordFixtures::Files
  config.include Spree::TestingSupport::RecordHelpers

  # A run that was killed never got to remove its fixtures. Reading them needs
  # the default store, which such a run has left behind as well.
  config.before(:suite) do
    fixtures = Spree::TestingSupport::RecordFixtures
    fixtures.delete(fixtures::SETS) if Spree::Store.exists?(default: true)
    fixtures.forget_tables
  end
end
