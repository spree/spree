module Spree
  module Imports
    module FileScans
      # Preflight for a products file: products are matched on their slug.
      # Also lists SKUs that more than one variant uses, which Spree refuses
      # unless the store turned the check off, and stock locations the store
      # does not have.
      class Products < Spree::Imports::FileScan
        # Distinct stock location names checked against the store.
        TRACKED_LOCATIONS = 1000

        def initialize(import)
          super
          # SKU hash => [the hash of its first variant's slug and options, that row]
          @variants_by_sku = {}
          @duplicate_sku_rows = Hash.new { |hash, sku| hash[sku] = [] }
          @stock_locations = Hash.new { |hash, name| hash[name] = [] }
        end

        protected

        def key_field
          'slug'
        end

        def count_existing(slugs)
          scope = store.products.where(slug: slugs)
          scope = scope.where(seller_id: import.seller_id) if import.seller_id
          scope.count
        end

        # Variant rows carry no name and image rows no price or SKU.
        def required_row_fields
          []
        end

        def inspect_row(attributes, row_number)
          note_sku(attributes, row_number)

          location = attributes['stock_location'].to_s.squish.downcase
          return if location.blank? || attributes['inventory_count'].blank?
          return unless @stock_locations.key?(location) || @stock_locations.size < TRACKED_LOCATIONS

          rows = @stock_locations[location]
          rows << row_number if rows.size < LISTED_ROWS
        end

        def finish
          unless store.preferred_disable_sku_validation
            @duplicate_sku_rows.each do |sku, rows|
              rows.each { |row_number| add_problem('duplicate_sku', row_number: row_number, value: sku) }
            end
          end

          known = known_stock_locations
          @stock_locations.each do |name, rows|
            next if known.include?(name)

            rows.each { |row_number| add_problem('unknown_stock_location', row_number: row_number, value: name) }
          end
        end

        def sample_record(attributes)
          return if attributes['name'].blank?

          currency = (attributes['currency'].presence || store.default_market&.currency).to_s.strip.upcase
          attributes.compact_blank.merge('currency' => currency)
        end

        private

        # A SKU is a duplicate once a row gives it to a variant with another
        # slug or other option values than the first row that used it.
        def note_sku(attributes, row_number)
          sku = attributes['sku'].to_s.strip.downcase
          return if sku.blank?

          options = (1..3).map { |index| attributes["option#{index}_value"].to_s.strip.downcase }
          variant = [attributes['slug'].to_s.strip.downcase, options].hash
          first_variant, first_row = @variants_by_sku[sku.hash] ||= [variant, row_number]
          return if first_variant == variant && !@duplicate_sku_rows.key?(sku)
          return unless @duplicate_sku_rows.key?(sku) || @duplicate_sku_rows.size < LISTED_PROBLEMS

          rows = @duplicate_sku_rows[sku]
          rows << first_row if rows.empty?
          rows << row_number if rows.size < LISTED_ROWS
        end

        def known_stock_locations
          return Set.new if @stock_locations.empty?

          locations = store.stock_locations
          locations = locations.where(seller_id: import.seller_id) if import.seller_id
          Set.new(locations.pluck(:name).map { |name| name.to_s.squish.downcase })
        end
      end
    end
  end
end
