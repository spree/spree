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
          name = attributes['catalog'].to_s.squish
          raise ArgumentError, I18n.t('spree.catalog_import_name_required') if name.blank?

          variant = find_variant
          catalog = cached_lookup(:catalog_import_catalog, name.downcase) { find_or_create_catalog(name) }

          if unpublished?
            catalog.remove_products([variant.product_id])
            return catalog
          end

          write_price(catalog.price_list, variant)
          catalog.add_products([variant.product_id])
          catalog
        end

        private

        def find_or_create_catalog(name)
          catalog = store.catalogs.where(Spree::Catalog.arel_table[:name].lower.eq(name.downcase)).order(:id).first
          return ensure_price_list(catalog) if catalog

          result = Spree.catalog_create_workflow.call(store: store, attributes: { name: name, active: false, price_list: { name: name } })
          raise ArgumentError, failure_message(result) unless result.success?

          result.value
        end

        # A catalog priced at base has no list yet; it gets one to hold the
        # file's prices.
        def ensure_price_list(catalog)
          return catalog if catalog.price_list

          result = Spree.catalog_price_list_workflow.call(catalog: catalog, attributes: { name: catalog.name })
          raise ArgumentError, failure_message(result) unless result.success?

          catalog.reload
        end

        def write_price(price_list, variant)
          currency = currency_for(attributes['currency'])
          amount = amount_for(attributes['price'], 'price')
          raise ArgumentError, I18n.t('spree.catalog_import_price_required') if amount.nil?

          compare_at = if mapped?('compare_at_price')
                         amount_for(attributes['compare_at_price'], 'compare_at_price')
                       else
                         price_list.prices.find_by(variant_id: variant.id, currency: currency, min_quantity: 1)&.compare_at_amount
                       end

          result = Spree::Prices::BulkUpsert.call(rows: [{
            variant_id: variant.id, currency: currency, price_list_id: price_list.id,
            min_quantity: nil, amount: amount, compare_at_amount: compare_at
          }])
          raise ArgumentError, failure_message(result) unless result.success?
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
