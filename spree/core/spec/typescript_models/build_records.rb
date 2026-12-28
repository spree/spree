# Fills an empty, migrated database with records for the integration tests of
# `packages/server`, and writes what Rails returns for each of them, so the tests
# can read the same records through the TypeScript models and compare.
#
# `scripts/test/typescript-models` runs both in a worktree. It creates new records
# on every run and deletes none.
require_relative 'schema'
require 'spree/testing_support/default_store'
require 'spree/testing_support/record_helpers'

module TypescriptModels
  class RecordBuilder
    include Spree::TestingSupport::RecordHelpers

    ENCRYPTION_KEYS = {
      'ACTIVE_RECORD_ENCRYPTION_PRIMARY_KEY' => 'typescript-models-primary-key',
      'ACTIVE_RECORD_ENCRYPTION_DETERMINISTIC_KEY' => 'typescript-models-deterministic-key',
      'ACTIVE_RECORD_ENCRYPTION_KEY_DERIVATION_SALT' => 'typescript-models-salt'
    }.freeze

    # A value for each column a record leaves empty, so every column is compared.
    SAMPLES = {
      string: 'sample', text: 'sample', decimal: BigDecimal('1.25'), integer: 7, boolean: true,
      datetime: Time.utc(2026, 2, 3, 4, 5, 6.789r), json: { 'nested' => { 'list' => [1, 'two'] } }
    }.freeze
    LEFT_EMPTY = %w[deleted_at completed_at owner_type owner_id viewable_type viewable_id].freeze

    # Named in Rails by a scope, in TypeScript by a filter.
    SCOPES = { 'Spree::Order' => %i[complete incomplete], 'Spree::Cart' => %i[complete incomplete] }.freeze

    def write(path)
      build
      File.write(path, JSON.pretty_generate(data))
    end

    private

    def store
      @store ||= Spree::TestingSupport::DefaultStore.find_or_create_default_store
    end

    def build
      @records = []
      build_catalog
      build_purchases
      build_encrypted_customer
      @records.map!(&:reload)
    end

    def build_catalog
      @product = add(create_product(name: "Lamp #{token}", store: store))
      @translation = add(@product.translations.create!(locale: 'pl', name: 'Lampa', slug: "lampa-#{token}"))
      add(@product.translations.create!(locale: 'de', name: 'Lampe', slug: "lampe-#{token}", deleted_at: Time.current))
      @variant = add(create_variant(product: @product, sku: "LAMP-#{token}"))
      @deleted_variant = add(create_variant(product: @product, sku: "GONE-#{token}"))

      @product_media = add(create_media(@product))
      @variant_image = add(create_media(@variant))
      @shown_on_variant = add(Spree::VariantMedia.create!(variant: @variant, asset: @product_media))
      add(Spree::VariantMedia.create!(variant: @deleted_variant, asset: @product_media))

      deleted_product = add(create_product(name: "Chair #{token}", store: store))
      @media_of_deleted_product = create_media(deleted_product)
      deleted_product.update_columns(deleted_at: Time.current)

      fill(@product, default_variant_id: @variant.id, primary_media_id: @product_media.id)
      fill(@variant, primary_media_id: @variant_image.id)
      fill(@product_media)
      fill(@translation)
      @deleted_variant.update_columns(deleted_at: Time.current)
    end

    def build_purchases
      @customer = add(create_customer(email: "buyer-#{token}@example.com", store: store))
      address = add(create_address(owner: @customer, address1: '1 Main St'))
      deleted_address = add(create_address(owner: @customer, address1: '2 Main St'))
      deleted_address.update_columns(deleted_at: Time.current)
      fill(address)
      fill(@customer, bill_address_id: address.id, ship_address_id: address.id)

      addresses = { bill_address_id: address.id, ship_address_id: address.id }
      @open_cart = add(create_purchase(Spree::Cart, customer: @customer))
      @completed_cart = add(create_purchase(Spree::Cart, customer: @customer))
      fill(@completed_cart, completed_at: Time.current, **addresses)

      @order = add(create_purchase(Spree::Order, customer: @customer))
      fill(@order, status: 'placed', completed_at: Time.current, cart_id: @completed_cart.id, **addresses)
      add(create_purchase(Spree::Order, customer: @customer))

      line_item = add(create_line_item(order_id: @order.id, variant_id: @variant.id))
      fill(line_item, cart_id: nil)
      add(create_line_item(order_id: @order.id, variant_id: @deleted_variant.id))
      add(create_line_item(cart_id: @open_cart.id, variant_id: @variant.id))
    end

    # What an app that adds `encrypts` to the customer model stores.
    def build_encrypted_customer
      @encrypted_customer = create_customer(email: "secret-#{token}@example.com", store: store)
      @plaintext = {
        first_name: 'Zoë', last_name: 'Deterministic', internal_note: 'Compressed, since it is long. ' * 20,
        phone: 'SHA-1', selected_locale: 'another key'
      }
      @encrypted_customer.update_columns(
        first_name: encrypt(@plaintext[:first_name]),
        last_name: encrypt(@plaintext[:last_name], key: 'DETERMINISTIC_KEY', deterministic: true),
        internal_note: encrypt(@plaintext[:internal_note]),
        phone: encrypt(@plaintext[:phone], digest: OpenSSL::Digest::SHA1),
        selected_locale: encrypt(@plaintext[:selected_locale], key: 'KEY_DERIVATION_SALT')
      )
      @encrypted_customers_order = create_purchase(Spree::Order, customer: @encrypted_customer)
    end

    def encrypt(text, key: 'PRIMARY_KEY', digest: OpenSSL::Digest::SHA256, deterministic: false)
      ActiveRecord::Encryption.config.key_derivation_salt = ENCRYPTION_KEYS.fetch('ACTIVE_RECORD_ENCRYPTION_KEY_DERIVATION_SALT')
      generator = ActiveRecord::Encryption::KeyGenerator.new(hash_digest_class: digest)
      secret = generator.derive_key_from(ENCRYPTION_KEYS.fetch("ACTIVE_RECORD_ENCRYPTION_#{key}"))
      provider = ActiveRecord::Encryption::KeyProvider.new(ActiveRecord::Encryption::Key.new(secret))

      ActiveRecord::Encryption::Encryptor.new.encrypt(text, key_provider: provider, cipher_options: { deterministic: deterministic })
    end

    def create_media(viewable)
      Spree::Media.create!(viewable: viewable, store: store, media_type: 'external_video', external_video_url: 'https://www.youtube.com/watch?v=dQw4w9WgXcQ')
    end

    def create_purchase(model, customer:)
      model.create!(store: store, customer: customer, email: customer.email, currency: 'USD')
    end

    # Written as rows: these tests are about what is stored, not how a line is priced.
    def create_line_item(attributes)
      now = Time.current
      row = { quantity: 2, price: BigDecimal('129.99'), currency: 'USD', created_at: now, updated_at: now }
      Spree::LineItem.find(Spree::LineItem.insert!(row.merge(attributes), returning: :id).first['id'])
    end

    def token
      @token ||= SecureRandom.hex(4)
    end

    def add(record)
      @records << record
      record
    end

    # `update_all` also writes the columns a model marks as read-only.
    def fill(record, attributes = {})
      facts = facts_for(record.class).fetch(:columns)
      empty = facts.select { |column| stored(record, column[:name]).nil? && LEFT_EMPTY.exclude?(column[:name]) }
      samples = empty.to_h { |column| [column[:name], sample(column)] }
      record.class.where(id: record.id).update_all(samples.merge(attributes.stringify_keys))
    end

    # What the column holds: Rails reads an empty `metadata` as `{}`.
    def stored(record, name)
      record[name] unless record.read_attribute_before_type_cast(name).nil?
    end

    def sample(column)
      return 'Spree::AdminUser' if column[:stores_class_name]

      column[:values]&.first || SAMPLES.fetch(column[:type])
    end

    def facts_for(model)
      @facts ||= Schema.new.data
      @facts.fetch(model.table_name)
    end

    def data
      {
        database: ActiveRecord::Base.connection.current_database,
        encryption_keys: ENCRYPTION_KEYS,
        records: @records.map { |record| expected(record) },
        scopes: SCOPES.flat_map { |model, scopes| scopes.map { |scope| scope_members(model.constantize, scope) } },
        media_of_deleted_product: @media_of_deleted_product.prefixed_id,
        encrypted_customer: {
          id: @encrypted_customer.prefixed_id, order_id: @encrypted_customers_order.prefixed_id, plaintext: @plaintext
        }
      }
    end

    def expected(record)
      {
        table: record.class.table_name,
        attributes: attributes(record),
        associations: associations(record)
      }
    end

    # The raw columns: an accessor may translate a value or compute it.
    def attributes(record)
      facts_for(record.class)[:columns].filter_map do |column|
        name = column[:name]
        next unless record.has_attribute?(name)

        [name, plain(name == 'id' ? record.try(:prefixed_id) : api_value(record, column))]
      end.to_h
    end

    def api_value(record, column)
      value = stored(record, column[:name])
      return record.api_value_for(column[:name], value) if record.respond_to?(:api_value_for)

      # A translation, which is not a Spree::Base.
      column[:references] ? "#{column[:references]}_#{Spree::PrefixedId::SQIDS.encode([value])}" : value
    end

    def plain(value)
      case value
      when BigDecimal then value.to_s('F')
      when Time then value.utc.iso8601(3)
      else value
      end
    end

    # The prefixed ids of the records an association returns; nil for a record
    # that has none.
    def associations(record)
      facts_for(record.class)[:associations].to_h do |association|
        found = Array(record.association(association[:name]).reader)
        [association[:name], found.map { |target| target.try(:prefixed_id) }.sort_by(&:to_s)]
      end
    end

    def scope_members(model, scope)
      { table: model.table_name, name: scope, ids: model.public_send(scope).map(&:prefixed_id).sort }
    end
  end
end

TypescriptModels::RecordBuilder.new.write(ARGV.fetch(0))
