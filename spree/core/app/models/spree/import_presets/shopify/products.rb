module Spree
  module ImportPresets
    module Shopify
      # Shopify's product export, in its current headers ("URL handle",
      # "SKU") and its older ones ("Handle", "Variant SKU").
      #
      # Shopify writes weight in grams, `deny`/`continue` for backorders and a
      # placeholder `Title` / `Default Title` option on single-variant
      # products. Its file has no currency column, so the currency is an
      # option, defaulting to the store's.
      class Products < Spree::ImportPreset
        self.key = 'shopify'
        self.import_type = 'Spree::Imports::Products'

        HANDLE_HEADERS = ['url handle', 'handle'].freeze
        SIGNATURE_HEADERS = [
          'continue selling when out of stock', 'variant inventory policy', 'weight value (grams)', 'variant grams',
          'inventory tracker', 'variant inventory tracker', 'body (html)', 'published on online store', 'seo title'
        ].freeze
        METAFIELD_HEADER = /\(product\.metafields\.(?<namespace>[^.()]+)\.(?<key>[^()]+)\)\s*\z/

        class << self
          def detect(headers)
            normalized = headers.map { |header| header.to_s.downcase.strip }
            return 0 unless normalized.intersect?(HANDLE_HEADERS)

            (normalized & SIGNATURE_HEADERS).size >= 2 ? 10 : 0
          end

          def columns
            {
              'slug' => ['URL handle', 'Handle'],
              'name' => ['Title'],
              'description' => ['Description', 'Body (HTML)'],
              'status' => ['Status'],
              'tags' => ['Tags'],
              'product_type' => ['Type'],
              'sku' => ['SKU', 'Variant SKU'],
              'barcode' => ['Barcodes', 'Barcode', 'Variant Barcode'],
              'price' => ['Price', 'Variant Price'],
              'compare_at_price' => ['Compare-at price', 'Variant Compare At Price'],
              'cost_price' => ['Cost per item'],
              'weight' => ['Weight value (grams)', 'Variant Grams'],
              'track_inventory' => ['Inventory tracker', 'Variant Inventory Tracker'],
              'inventory_count' => ['Inventory quantity', 'Variant Inventory Qty'],
              'inventory_backorderable' => ['Continue selling when out of stock', 'Variant Inventory Policy'],
              'option1_name' => ['Option1 name'],
              'option1_value' => ['Option1 value'],
              'option2_name' => ['Option2 name'],
              'option2_value' => ['Option2 value'],
              'option3_name' => ['Option3 name'],
              'option3_value' => ['Option3 value'],
              'image1_src' => ['Product image URL', 'Image Src'],
              'image1_position' => ['Image position'],
              'image1_alt' => ['Image alt text'],
              'variant_image_src' => ['Variant image URL', 'Variant Image'],
              'meta_title' => ['SEO title'],
              'meta_description' => ['SEO description']
            }
          end

          # Metafield columns map to the custom field with the same namespace
          # and key.
          def columns_for(_import, headers)
            aliases = columns
            headers.each do |header|
              match = METAFIELD_HEADER.match(header.to_s)
              aliases = aliases.merge("custom_field.#{match[:namespace]}.#{match[:key].strip}" => [header]) if match
            end
            aliases
          end

          # Leaves the quantity out when the store keeps stock in more than
          # one place, even when an earlier import mapped it: Shopify's count
          # is for one location, and the stock levels import carries one
          # count per location.
          def unavailable_fields(import)
            import.store.stock_locations.active.count > 1 ? %w[inventory_count] : []
          end

          def options
            [{ name: 'currency', type: :currency, required: true, default: ->(import) { import.store.default_market&.currency } }]
          end
        end

        def transform(attributes, _raw_row)
          attributes = attributes.dup
          attributes['currency'] = options['currency'] if attributes['currency'].blank?
          attributes['barcode'] = first_barcode(attributes['barcode']) if attributes['barcode'].present?
          attributes['weight_unit'] = 'g' if attributes['weight'].present?
          attributes['status'] = attributes['status'].to_s.strip.downcase if attributes['status'].present?
          translate_inventory(attributes)
          drop_placeholder_options(attributes)
          attributes
        end

        private

        # Several barcodes are separated by semicolons, each with an optional
        # type such as `gtin:`. Spree keeps one per variant.
        def first_barcode(value)
          value.to_s.split(/(?<!\\);/).first.to_s.sub(/\A[a-z0-9_]+:/i, '').delete('\\').strip.presence
        end

        # A blank tracker means "not tracked", but only on a variant's row:
        # an image-only row has no variant to change.
        def translate_inventory(attributes)
          variant_row = attributes['price'].present? || attributes['sku'].present?
          attributes['track_inventory'] = attributes['track_inventory'].present?.to_s if attributes.key?('track_inventory') && variant_row

          policy = attributes['inventory_backorderable'].to_s.strip.downcase
          attributes['inventory_backorderable'] = { 'continue' => 'true', 'deny' => 'false' }.fetch(policy, attributes['inventory_backorderable'])
        end

        def drop_placeholder_options(attributes)
          (1..3).each do |index|
            name = attributes["option#{index}_name"].to_s.strip
            value = attributes["option#{index}_value"].to_s.strip
            next unless value == 'Default Title' && (name.blank? || name.casecmp?('Title'))

            attributes["option#{index}_name"] = nil
            attributes["option#{index}_value"] = nil
          end
        end
      end
    end
  end
end
