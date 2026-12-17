module Spree
  module Imports
    module RowProcessors
      # Sets one variant's count at one location, absolutely, through
      # `Variant#set_stock`: the difference is recorded as an adjustment, so a
      # re-import makes Spree match the file.
      #
      # Locations are named, never created: a typo must fail the row rather
      # than open a warehouse. A seller's import reaches only that seller's
      # variants and active locations.
      class StockLevel < Base
        COUNT_FORMAT = /\A\d+\z/
        OPTION_FIELDS = %w[option1_value option2_value option3_value].freeze

        def initialize(row, **)
          super
          @store = import.store
          @seller = import.seller
        end

        attr_reader :store, :seller

        # @return [Spree::StockLevel]
        def process!
          count = count_for(attributes['count_on_hand'])
          variant = find_variant
          location = find_stock_location(variant)

          variant.set_stock(count, backorderable, location)
          variant.stock_levels.find_by!(stock_location: location)
        end

        private

        def find_variant
          sku = attributes['sku'].to_s.strip
          return find_variant_by_options if sku.blank?

          variants = variant_scope.where(Spree::Variant.arel_table[:sku].lower.eq(sku.downcase)).limit(2).to_a
          raise ArgumentError, I18n.t('spree.stock_level_import_unknown_sku', sku: sku) if variants.empty?
          raise ArgumentError, I18n.t('spree.stock_level_import_ambiguous_sku', sku: sku) if variants.many?

          variants.first
        end

        # A file with no SKUs names a variant by its product and option
        # values, as an inventory export from another platform does. Values
        # compare the way option values are stored, so "Extra Large" finds
        # `extra-large`; their order in the file does not matter.
        def find_variant_by_options
          slug = attributes['slug'].to_s.strip.downcase
          raise ArgumentError, I18n.t('spree.stock_level_import_sku_or_slug_required') if slug.blank?

          product = product_scope.find_by(slug: slug)
          raise ArgumentError, I18n.t('spree.stock_level_import_unknown_slug', slug: slug) if product.nil?

          values = OPTION_FIELDS.filter_map { |field| attributes[field].to_s.strip.parameterize.presence }.sort
          return product.default_variant if values.empty? && !product.has_variants?

          matches = product.variants.includes(:option_values).select do |variant|
            [variant.option_values.map(&:name), variant.option_values.map { |value| value.label.to_s.parameterize }].any? do |names|
              names.sort == values
            end
          end
          return matches.first if matches.one?

          raise ArgumentError, I18n.t('spree.stock_level_import_unknown_variant', slug: slug,
                                                                                  options: OPTION_FIELDS.filter_map { |field|
                                                                                    attributes[field].presence
                                                                                  }.join(' / '))
        end

        def variant_scope
          scope = store.variants
          seller.present? ? scope.where(product_id: product_scope.select(:id)) : scope
        end

        def product_scope
          seller.present? ? store.products.where(seller_id: seller.id) : store.products
        end

        # Matched by name, or by the internal name staff see, ignoring case.
        # An operator reaches the marketplace's locations and those of the
        # variant's seller; a seller only their own active ones.
        def find_stock_location(variant)
          name = attributes['stock_location'].to_s.squish
          raise ArgumentError, I18n.t('spree.stock_level_import_stock_location_required') if name.blank?

          owner_ids = seller.present? ? [seller.id] : [nil, variant.product.seller_id].uniq
          cached_lookup(:stock_level_import_location, owner_ids, name.downcase) do
            matching_location(owner_ids, name)
          end || raise(ArgumentError, I18n.t('spree.stock_level_import_unknown_stock_location', name: name))
        end

        # The seller's own location before the marketplace's, and a name
        # before an internal name; names are unique per owner, internal names
        # are not, so two locations matching only by internal name fail the row.
        def matching_location(owner_ids, name)
          locations = store.stock_locations.where(seller_id: owner_ids)
          locations = locations.active if seller.present?
          table = Spree::StockLocation.arel_table
          by_name = table[:name].lower.eq(name.downcase)
          candidates = locations.where(by_name.or(table[:admin_name].lower.eq(name.downcase))).to_a
          rank = ->(location) { [location.seller_id.nil? ? 1 : 0, location.name.casecmp?(name) ? 0 : 1] }
          best = candidates.group_by(&rank).min_by(&:first)&.last
          raise ArgumentError, I18n.t('spree.stock_level_import_ambiguous_stock_location', name: name) if best&.many?

          best&.first
        end

        # Whole units, zero or more: a stock level refuses to be set below
        # zero by hand.
        def count_for(value)
          text = value.to_s.strip
          count = text.to_i if text.match?(COUNT_FORMAT)
          return count if count && count <= Spree::StockMovement::QUANTITY_LIMITS[:max]

          raise ArgumentError, I18n.t('spree.stock_level_import_invalid_count', value: text)
        end

        # Blank leaves the level's setting alone.
        def backorderable
          value = attributes['backorderable'].to_s.strip
          return nil if value.blank?

          value.downcase.in?(%w[true yes 1 y])
        end
      end
    end
  end
end
