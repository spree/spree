# Fills an empty, migrated database with records for the integration tests of
# `packages/server`, and writes what Rails returns for each of them, so the tests
# can read the same records through the TypeScript models and compare.
#
# `scripts/test/typescript-models` runs both in a worktree. It creates new records
# on every run and deletes none.
require_relative 'linked_rows'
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

    LEFT_EMPTY = %w[deleted_at completed_at owner_type owner_id viewable_type viewable_id].freeze

    # Named in Rails by a scope, in TypeScript by a filter.
    SCOPES = { 'Spree::Order' => %i[complete incomplete], 'Spree::Cart' => %i[complete incomplete] }.freeze

    # As older versions wrote them, with a key that is a secret since.
    OLD_SETTINGS = {
      'default_commission_tax_rate' => 7.5, 'low_stock_threshold' => '12', 'gift_card_default_validity_days' => '',
      'guest_checkout' => 'false', 'auto_approve_sellers' => '1', 'signing_private_key' => 'sample'
    }.freeze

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
      @fills = []
      # The orders below are of these.
      [store, store.default_channel, store.default_market].each { |record| fill(add(record)) }
      build_catalog
      build_purchases
      build_custom_fields
      build_external_references
      build_files
      build_encrypted_customer
      link_records
      @records.map!(&:reload)
    end

    # Gives every other model a row, and every empty column of these records a value.
    def link_records
      @linked = LinkedRows.new(schema, @records)
      @linked.insert.each { |record| add(record) }
      @linked.fill
      build_defaults
      ActiveRecord::Base.no_touching { build_attached }
      attach_files
      @fills.each { |record, attributes| fill_now(record.reload, attributes) }
    end

    # What the rows have no example of: the store's package type, the tax of the sale
    # rather than of a return, a rule of the store's channel, and what is deleted.
    def build_defaults
      add(store.package_types.create!(name: "Box #{token}", kind: 'box', default: true))
      add(insert_row(Spree::TaxLine, order_id: @order.id, label: 'VAT', rate: 0.2, amount: 1, included: false))
      add(store.default_channel.order_routing_rules.first)
      add_deleted_copy(store, code: "gone-#{token}", preferences: @linked.settings(Spree::Store).merge(OLD_SETTINGS))
      add_deleted_copy(store.default_market, name: "Gone #{token}", preferences: nil)
    end

    def add_deleted_copy(record, **changes)
      copied = record.attributes.slice(*record.class.column_names).except('id', 'setup_token', 'created_at', 'updated_at').symbolize_keys
      add(insert_row(record.class, **copied, default: false, deleted_at: Time.current, **changes))
    end

    # Every model that can have a custom field, a reference, media or an address gets
    # one. The store's `media` are all that it holds, whatever they are of.
    def build_attached
      definition = @custom_fields.first.custom_field_definition
      [store, *@linked.records].uniq { |record| record.class.table_name }.each(&:reload).each do |owner|
        keys = facts_for(owner.class)[:associations].to_h { |association| association.values_at(:name, :foreign_key) }
        add(create_custom_field(owner, definition, 'Pine')) if keys[:custom_fields] == 'resource_id'
        add(create_reference(owner)) if keys[:external_references] == 'resource_id'
        add(create_address(owner: owner, address1: '3 Main St')) if keys.key?(:addresses)
        add(create_media(owner)) if keys[:media] == 'viewable_id'
      end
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

      fill(add(@product.delivery_profile))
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
      fill(add(create_purchase(Spree::Order, customer: @customer)), status: 'draft')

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
      [@product, @variant, @order, @line_item, @product_media].each { |owner| add(create_reference(owner)) }
    end

    def create_reference(owner)
      Spree::ExternalReference.create!(store: store, resource: owner, system: 'erp', external_id: "#{owner.class}-#{owner.id}-#{token}",
                                       metadata: { 'etag' => 1 })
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

    # One in each place that has none.
    def attach_files
      @records.uniq(&:class).each do |record|
        facts_for(record.class).fetch(:files, {}).each_key do |slot|
          attach(record, slot, "#{slot}.pdf", 'application/pdf') unless record.public_send(slot).attached?
        end
      end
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
      facts_for(record.class).fetch(:files, {}).keys.flat_map do |slot|
        attached = record.public_send(slot)
        blobs = attached.respond_to?(:blobs) ? attached.blobs : [attached.blob].compact
        blobs.map { |blob| { slot: slot, filename: blob.filename.to_s, content_type: blob.content_type, byte_size: blob.byte_size } }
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
      insert_row(Spree::LineItem, quantity: 2, price: BigDecimal('129.99'), currency: 'USD', **attributes)
    end

    def insert_row(model, **attributes)
      now = Time.current
      row = { created_at: now, updated_at: now, **attributes }
      model.unscoped.find(model.unscoped.insert!(row, returning: :id).first['id'])
    end

    def token
      @token ||= SecureRandom.hex(4)
    end

    def add(record)
      @records << record
      record
    end

    # Done at the end, when there is a record for each key to point at.
    def fill(record, attributes = {})
      @fills << [record, attributes]
    end

    # `update_all` also writes the columns a model marks as read-only.
    def fill_now(record, attributes)
      empty = facts_for(record.class).fetch(:columns).select do |column|
        stored(record, column[:name]).nil? && LEFT_EMPTY.exclude?(column[:name]) && LinkedRows::ENCODED.exclude?(column[:name])
      end
      samples = empty.to_h { |column| [column[:name], @linked.value(record.class, column)] }
      values = samples.merge(attributes.stringify_keys)
      record.class.unscoped.where(id: record.id).update_all(values) if values.any?
    end

    # What the column holds. A model may read it as something else: an empty
    # `metadata` as `{}`, settings with their defaults, a card's month as a number.
    def stored(record, name)
      model = record.class
      return record[name] if model.encrypted_attributes&.include?(name.to_sym) || model.defined_enums.key?(name)

      row = model.connection.select_all(model.unscoped.where(id: record.id).to_sql)
      row.columns.zip(row.cast_values.first).to_h[name]
    end

    def facts_for(model)
      schema.data.fetch(model.table_name)
    end

    def schema
      @schema ||= Schema.new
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
      return settings(record, value || {}) if column[:name] == 'preferences' && facts_for(record.class)[:preferences]
      return Spree::ApiTyped.api_type_for(value) if Schema::PROVIDER_COLUMNS.key?("#{record.class.table_name}.#{column[:name]}")
      return record.api_value_for(column[:name], value) if record.respond_to?(:api_value_for)

      # A translation, which is not a Spree::Base.
      column[:references] ? record.class.reflect_on_association(:translated_model).klass.prefixed_id_for(value) : value
    end

    # What the Admin API returns for them. One whose default Rails computes reads as
    # null in TypeScript when it is not stored.
    def settings(record, stored)
      values = record.serialized_preferences.except(*record.class.secret_preference_names.map(&:to_s))
      Schema::PREFERENCE_CLASSES.fetch(record.class.name, {}).each_key do |name|
        values[name.to_s] = Spree::ApiTyped.api_type_for(values[name.to_s])
      end
      Schema::PREFERENCE_IDS.fetch(record.class.name, {}).each do |name, target|
        values[name.to_s] = target.constantize.prefixed_id_for(values[name.to_s]) if values[name.to_s]
      end
      computed = record.class.preference_definitions.select { |_, definition| definition[:dynamic_default] }.keys.map(&:to_s)
      values.merge((computed - stored.keys).index_with(nil))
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
        owner = association[:declared_by] ? record.becomes(association[:declared_by].constantize) : record
        found = Array(owner.association(association[:name]).reader)
        [association[:name], found.map { |target| target.try(:prefixed_id) }.sort_by(&:to_s)]
      end
    end

    def scope_members(model, scope)
      { table: model.table_name, name: scope, ids: model.public_send(scope).map(&:prefixed_id).sort }
    end
  end
end

TypescriptModels::RecordBuilder.new.write(ARGV.fetch(0))
