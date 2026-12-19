module Spree
  module Imports
    module RowProcessors
      # One variant of one catalog. The first row naming a catalog finds it by
      # name, or creates it inactive with a price list of its own; every row
      # then adds its product to the assortment and writes its fixed price to
      # that list.
      #
      # `published` set to false takes the product out instead.
      class Catalog < Base
        def initialize(row, **)
          super
          @store = import.store
        end

        attr_reader :store

        # @return [Spree::Catalog]
        def process!
          raise ArgumentError, I18n.t('spree.catalog_import_not_permitted') unless import.current_ability.can?(:update, Spree::Catalog)

          name = attributes['catalog'].to_s.squish
          raise ArgumentError, I18n.t('spree.catalog_import_name_required') if name.blank?

          # Everything the row says is checked before anything is written.
          variant = find_variant
          price = parsed_price unless unpublished?
          cache_key = [:catalog_import_catalog, name.downcase]

          Spree::Catalog.transaction do
            # Re-read, so a row writes to the list the catalog has now, even if
            # an editor swapped it since the previous row. Not locked: a price
            # list edit locks the list before its catalog.
            catalog = cached_lookup(*cache_key) { find_or_create_catalog(name) }.reload
            # Per catalog, not only per class: a role may manage some catalogs.
            raise ArgumentError, I18n.t('spree.catalog_import_not_permitted') unless import.current_ability.can?(:update, catalog)

            unpublished? ? remove_product(catalog, variant) : add_product(ensure_price_list(catalog), variant, price)
            catalog
          end
        rescue StandardError
          # A catalog created in the rolled-back transaction is gone.
          import.row_lookup_cache.delete(cache_key) if cache_key
          raise
        end

        private

        def find_or_create_catalog(name)
          catalog = store.catalogs.where(Spree::Catalog.arel_table[:name].lower.eq(name.downcase)).order(:id).first
          return catalog if catalog
          unless import.current_ability.can?(:create, store.catalogs.new(name: name, active: false))
            raise ArgumentError, I18n.t('spree.catalog_import_not_permitted')
          end

          result = Spree.catalog_create_workflow.call(store: store, attributes: { name: name, active: false, price_list: { name: name } })
          raise ArgumentError, failure_message(result) unless result.success?

          result.value
        end

        # A catalog priced at base has no list yet; it gets one to hold the
        # file's prices. Removing a product needs none.
        def ensure_price_list(catalog)
          return catalog if catalog.price_list

          result = Spree.catalog_price_list_workflow.call(catalog: catalog, attributes: { name: catalog.name })
          raise ArgumentError, failure_message(result) unless result.success?

          catalog.reload
        end

        # @return [Hash] currency, amount, and compare_at when the file has
        #   that column
        def parsed_price
          amount = amount_for(attributes['price'], 'price')
          raise ArgumentError, I18n.t('spree.catalog_import_price_required') if amount.nil?

          price = { currency: currency_for(attributes['currency']), amount: amount }
          price[:compare_at] = amount_for(attributes['compare_at_price'], 'compare_at_price') if mapped?('compare_at_price')
          price
        end

        def add_product(catalog, variant, price)
          # Locked, then checked it is still this catalog's list: an editor
          # may have detached it since the catalog was read. Lists before
          # catalogs, the order a price list edit takes them in.
          price_list = Spree::PriceList.lock.find_by(id: catalog.price_list&.id, catalog_id: catalog.id)
          raise ArgumentError, I18n.t('spree.catalog_import_price_list_changed', name: catalog.name) if price_list.nil?

          # A file without the column keeps the compare-at price the list has.
          compare_at = price.fetch(:compare_at) do
            price_list.prices.find_by(variant_id: variant.id, currency: price[:currency], min_quantity: 1)&.compare_at_amount
          end

          result = Spree::Prices::BulkUpsert.call(rows: [{
            variant_id: variant.id, currency: price[:currency], price_list_id: price_list.id,
            min_quantity: nil, amount: price[:amount], compare_at_amount: compare_at
          }])
          raise ArgumentError, failure_message(result) unless result.success?

          catalog.add_products([variant.product_id])
        end

        # An active catalog with no products restricts nothing, so a file
        # never empties one: its buyers would suddenly see every product.
        # Its list, then the catalog, are locked in the order a price edit
        # takes them, and its products are read with a locking read, which
        # sees what other imports committed while this one waited.
        def remove_product(catalog, variant)
          Spree::PriceList.lock.find_by(catalog_id: catalog.id)
          catalog.lock!
          product_ids = catalog.catalog_products.lock.pluck(:product_id)
          if catalog.active && product_ids == [variant.product_id]
            raise ArgumentError, I18n.t('spree.catalog_import_last_product', name: catalog.name)
          end

          catalog.remove_products([variant.product_id])
        end

        # Exactly one of the store's variants: a SKU is unique per seller, not
        # per store, so two sellers' listings can share one.
        def find_variant
          sku = attributes['sku'].to_s.strip
          raise ArgumentError, I18n.t('spree.catalog_import_sku_required') if sku.blank?

          variants = store.variants.where(Spree::Variant.arel_table[:sku].lower.eq(sku.downcase)).limit(2).to_a
          raise ArgumentError, I18n.t('spree.catalog_import_unknown_sku', sku: sku) if variants.empty?
          raise ArgumentError, I18n.t('spree.catalog_import_ambiguous_sku', sku: sku) if variants.many?

          variants.first
        end

        # The file's column first, then the currency of the store's default market.
        def currency_for(value)
          currency = (value.to_s.strip.presence || store.default_market&.currency).to_s.upcase
          return currency if cached_lookup(:catalog_import_currencies) { store.supported_currencies_list.map(&:iso_code) }.include?(currency)

          raise ArgumentError, I18n.t('spree.catalog_import_unsupported_currency', currency: currency)
        end

        def amount_for(value, column)
          amount = Spree::Money::Rounding.parse_decimal(value)
          raise Spree::Money::InvalidFormat if amount&.negative?

          amount
        rescue Spree::Money::InvalidFormat
          raise ArgumentError, I18n.t('spree.import_invalid_number', column: column, value: value.to_s.strip)
        end

        def unpublished?
          attributes['published'].to_s.strip.downcase.in?(%w[false no 0 n])
        end

        def mapped?(field)
          cached_lookup(:catalog_import_mapped_fields) { import.mappings.mapped.pluck(:schema_field) }.include?(field)
        end

        def failure_message(result)
          result.error.to_s.presence || I18n.t('spree.catalog_import_failed')
        end
      end
    end
  end
end
