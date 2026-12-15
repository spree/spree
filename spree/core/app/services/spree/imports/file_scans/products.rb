module Spree
  module Imports
    module FileScans
      # Preflight for a products file: products are matched on their slug.
      # Also lists SKUs that more than one variant uses, which Spree refuses
      # unless the store turned the check off, and stock locations the store
      # does not have.
      class Products < Spree::Imports::FileScan
        def initialize(import)
          super
          @variants_by_sku = Hash.new { |hash, sku| hash[sku] = { variants: Set.new, rows: [] } }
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
          sku = attributes['sku'].to_s.strip.downcase
          if sku.present?
            options = (1..3).map { |index| attributes["option#{index}_value"].to_s.strip.downcase }
            entry = @variants_by_sku[sku]
            entry[:variants] << [attributes['slug'].to_s.strip.downcase, options]
            entry[:rows] << row_number
          end

          location = attributes['stock_location'].to_s.squish
          @stock_locations[location.downcase] << row_number if location.present? && attributes['inventory_count'].present?
        end

        def finish
          unless store.preferred_disable_sku_validation
            @variants_by_sku.each do |sku, entry|
              next if entry[:variants].size < 2

              entry[:rows].each { |row_number| add_problem('duplicate_sku', row_number: row_number, value: sku) }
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
