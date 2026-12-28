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

    CUSTOM_FIELD_VALUES = {
      'short_text' => 'Oak', 'long_text' => "Two\nlines", 'rich_text' => '<p>Oiled <b>oak</b></p>', 'number' => '12.50',
      'boolean' => 'false', 'json' => '{"finish":{"coats":2}}', 'date' => '2026-02-03', 'date_time' => '2026-02-03T04:05:06Z',
      'choice' => 'matte', 'several' => '["matte","gloss"]'
    }.freeze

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
      build_custom_fields
      build_external_references
      build_files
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
      add(Spree::VariantMedia.create!(variant: @variant, asset: @product_media))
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
      @address = add(create_address(owner: @customer, address1: '1 Main St'))
      deleted_address = add(create_address(owner: @customer, address1: '2 Main St'))
      deleted_address.update_columns(deleted_at: Time.current)
      fill(@address)
      fill(@customer, bill_address_id: @address.id, ship_address_id: @address.id)

      addresses = { bill_address_id: @address.id, ship_address_id: @address.id }
      @open_cart = add(create_purchase(Spree::Cart, customer: @customer))
      @completed_cart = add(create_purchase(Spree::Cart, customer: @customer))
      fill(@completed_cart, completed_at: Time.current, **addresses)

      @order = add(create_purchase(Spree::Order, customer: @customer))
      fill(@order, status: 'placed', completed_at: Time.current, cart_id: @completed_cart.id, **addresses)
      add(create_purchase(Spree::Order, customer: @customer))

      @line_item = add(create_line_item(order_id: @order.id, variant_id: @variant.id))
      fill(@line_item, cart_id: nil)
      add(create_line_item(order_id: @order.id, variant_id: @deleted_variant.id))
      add(create_line_item(cart_id: @open_cart.id, variant_id: @variant.id))
    end

    # Saved without validation: an address or a cart no longer gets a definition
    # of its own, but may still have values.
    def build_custom_fields
      @custom_fields = CUSTOM_FIELD_VALUES.map do |key, value|
        definition = add(create_definition(key))
        add(create_custom_field(@product, definition, value))
      end

      text = @custom_fields.first
      fill(text.custom_field_definition, validations: { required: true, max: 20 })
      add(text.custom_field_definition.translations.create!(locale: 'pl', label: 'Drewno'))
      add(text.translations.create!(locale: 'pl', value: 'Dąb'))

      choice = add(@custom_fields.last.custom_field_definition.choices.first)
      add(choice.translations.create!(locale: 'pl', label: 'Matowy'))

      [@customer, @address, @open_cart, @order, @line_item, @variant, @product_media].each do |owner|
        add(create_custom_field(owner, text.custom_field_definition, 'Pine'))
      end
    end

    def create_definition(key)
      choice = %w[choice several].include?(key)
      store.custom_field_definitions.create!(
        namespace: "specs_#{token}", key: key, label: key.humanize, resource_type: 'Spree::Product',
        field_type: choice ? 'choice' : key, storefront_visible: key != 'json',
        validations: ({ multiple: key == 'several', choices: [{ value: 'matte', label: 'Matte' }, { value: 'gloss', label: 'Gloss' }] } if choice)
      )
    end

    def create_custom_field(owner, definition, value)
      definition.field_type_class.new(resource: owner, custom_field_definition: definition, value: value).tap { |field| field.save!(validate: false) }
    end

    def build_external_references
      [@product, @variant, @order, @line_item, @product_media].each_with_index do |owner, index|
        add(Spree::ExternalReference.create!(store: store, resource: owner, system: 'erp', external_id: "MAT-#{token}-#{index}",
                                             metadata: { 'etag' => index }))
      end
    end

    # The order has the cart's document, as after checkout.
    def build_files
      attach(@product_media, :attachment, 'lamp.png', 'image/png')
      attach(@product_media, :poster, 'poster.webp', 'image/webp')
      attach(@customer, :avatar, 'buyer.png', 'image/png')
      attach(@completed_cart, :po_document, 'order 100.pdf', 'application/pdf')
      ActiveStorage::Attachment.insert!({ name: 'po_document', record_type: 'Spree::Order', record_id: @order.id,
                                          blob_id: @completed_cart.reload.po_document.blob.id, created_at: Time.current })
      build_thumbnail
    end

    # As Rails stores one it made of an image; `files` leaves it out.
    def build_thumbnail
      thumbnail = @product_media.reload.attachment.blob.variant_records.create!(variation_digest: SecureRandom.hex)
      attach(thumbnail, :image, "thumbnail-#{token}.webp", 'image/webp')
    end

    # Only the rows matter here, so no bytes are stored.
    def attach(record, slot, filename, content_type)
      ActiveStorage::Attachment.where(record_type: record.class.polymorphic_name, record_id: record.id, name: slot).delete_all
      blob = ActiveStorage::Blob.create!(key: SecureRandom.hex, filename: filename, content_type: content_type, byte_size: 1234,
                                         checksum: 'none', service_name: Spree.public_storage_service_name)
      ActiveStorage::Attachment.insert!({ name: slot, record_type: record.class.polymorphic_name, record_id: record.id,
                                          blob_id: blob.id, created_at: Time.current })
    end

    def files(record)
      facts_for(record.class).fetch(:files, {}).keys.filter_map do |slot|
        blob = record.public_send(slot).blob
        { slot: slot, filename: blob.filename.to_s, content_type: blob.content_type, byte_size: blob.byte_size } if blob
      end
    end

    # What Rails answers in each language, with the store's fallbacks.
    def translations
      I18n.available_locales |= %i[pl pl-PL de fr]
      previous = Mobility.store_based_fallbacks
      Mobility.store_based_fallbacks = I18n::Locale::Fallbacks.new('en', 'pl' => ['en'], 'pl-PL' => ['en'], 'de' => ['en'], 'fr' => ['en'])

      %w[pl pl-PL de fr].map do |locale|
        Mobility.with_locale(locale) do
          product = Spree::Product.find(@product.id)
          { locale: locale, name: product.name, slug: product.slug, description: product.description,
            custom_field: Spree::CustomField.find(@custom_fields.first.id).value }
        end
      end
    ensure
      Mobility.store_based_fallbacks = previous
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
        product_id: @product.prefixed_id,
        translations: translations,
        custom_field_values: @custom_fields.to_h { |field| [field.prefixed_id, plain(field.serialize_value)] },
        encrypted_customer: {
          id: @encrypted_customer.prefixed_id, order_id: @encrypted_customers_order.prefixed_id, plaintext: @plaintext
        }
      }
    end

    def expected(record)
      {
        table: record.class.table_name,
        attributes: attributes(record),
        associations: associations(record),
        files: files(record)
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
      column[:references] ? record.class.reflect_on_association(:translated_model).klass.prefixed_id_for(value) : value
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
