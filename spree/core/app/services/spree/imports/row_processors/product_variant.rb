module Spree
  module Imports
    module RowProcessors
      class ProductVariant < Base
        self.writes_custom_fields = true

        OPTION_TYPES_COUNT = 3
        CATEGORY_FIELDS = %w[category1 category2 category3].freeze
        # Written as plain decimals ("16.50"): the models store text as sent,
        # and "1,599.99" or "16,50" would otherwise be saved as 1 or 16.
        DECIMAL_FIELDS = %w[price compare_at_price cost_price weight height width depth carton_weight].freeze
        # What the seller products endpoint refuses: a seller reaches `active`
        # only through review; tags, categories and the tax category are the
        # marketplace's; and image URLs would make the server fetch an address
        # the seller chose. Custom fields are left out by prefix below.
        self.seller_withheld_fields = (%w[status tags tax_category image1_src image2_src image3_src variant_image_src] + CATEGORY_FIELDS).freeze
        IMAGE_COUNT = 3
        # Earlier rows of a product read for its option names on a retry.
        OPTION_NAME_ROWS = 100
        # Written onto the variant as given, when the row has a value.
        VARIANT_ATTRIBUTES = %w[
          sku barcode cost_price weight weight_unit height width depth dimensions_unit track_inventory hs_code
          country_of_origin customs_description units_per_carton carton_weight cartons_per_pallet
        ].freeze

        def initialize(row, **)
          super
          ensure_decimals!
          @store = row.store
          @seller = import.seller
          if seller.present?
            @attributes = attributes.except(*seller_withheld_fields).reject { |column, _| column.to_s.start_with?('custom_field.') }
            ensure_seller_options_exist!
          end
          # Before the product is saved: rows are not wrapped in a transaction,
          # so an unknown location must fail the row with nothing written.
          @stock_location = import_stock_location if attributes['inventory_count'].present?
          @product = ensure_product_exists
        end

        attr_reader :product, :store, :seller, :stock_location

        def process!
          # Again now the product is known: a value with no name in the file
          # only now resolves to the product's option.
          ensure_seller_options_exist! if seller.present?
          option_value_variants = options.any? ? prepare_option_value_variants : []
          variant = find_or_build_variant(option_value_variants)

          VARIANT_ATTRIBUTES.each do |field|
            variant.public_send(:"#{field}=", attributes[field].to_s.strip) if attributes[field].present?
          end
          variant.option_value_variants = option_value_variants if options.any? && option_values_differ?(variant, option_value_variants)

          if attributes['carton'].present?
            carton = prepare_carton
            variant.carton_package_type = carton if carton.present?
          end

          if attributes['tax_category'].present?
            tax_category = prepare_tax_category
            variant.tax_category = tax_category if tax_category.present?
          end

          variant.save!

          if attributes['price'].present?
            currency = (attributes['currency'].presence || store.default_currency).to_s.strip.upcase
            variant.set_price(currency, attributes['price'], attributes['compare_at_price'])
          end

          if attributes['inventory_count'].present?
            variant.set_stock(
              attributes['inventory_count'].to_i,
              attributes['inventory_backorderable']&.to_b,
              stock_location
            )
          end

          handle_images(variant)

          remove_placeholder_default_variant if options.any?

          # A row that resolves to a real option variant owns that Variant; a
          # product/header row resolves to the option-less default (a placeholder
          # that may later be removed), so it owns the Product instead — keeping the
          # import row linked to a record that always survives.
          variant.option_values.any? ? variant : product
        end

        private

        # A product row links the product, or its first variant when the row
        # carries options, so either counts.
        def written_by_this_import?(record)
          return super unless record.is_a?(Spree::Product)

          import.rows.where(item: record).
            or(import.rows.where(item_type: Spree::Variant.name, item_id: record.variants.unscope(:order).select(:id))).
            exists?
        end

        def find_or_build_variant(option_value_variants)
          if attributes['sku'].present?
            product.variants.where(
              Spree::Variant.arel_table[:sku].lower.eq(attributes['sku'].strip.downcase)
            ).first || product.variants.new
          elsif options.empty?
            product.default_variant
          else
            # Without a SKU a variant is known by its option values, so
            # importing the same file again updates it.
            variant_with_option_values(option_value_variants) || product.variants.new
          end
        end

        def ensure_decimals!
          DECIMAL_FIELDS.each do |column|
            Spree::Money::Rounding.parse_decimal(attributes[column])
          rescue Spree::Money::InvalidFormat
            raise ArgumentError, I18n.t('spree.import_invalid_number', column: column, value: attributes[column].to_s.strip)
          end
        end

        # A product-header (options-empty) row creates an option-less default
        # variant to hold product-level attributes. Once an option-bearing
        # variant exists, that placeholder is a leftover — remove it and
        # re-point the default so the product has exactly its option variants.
        def remove_placeholder_default_variant
          placeholders = product.variants.where.missing(:option_value_variants)
          return if placeholders.empty?

          placeholders.destroy_all
          product.update_column(:default_variant_id, product.variants.reload.first&.id)
        end

        # Whether this row carries the product itself, as opposed to only one of
        # its variants. A row is a product row when it has no options at all, or
        # when it names the product alongside them — an export (and Shopify's
        # own CSV) writes the product's attributes on its first variant's row,
        # so that row has to both create the product and create a variant.
        def product_row?
          !option_values? || has_product_attributes?
        end

        def ensure_product_exists
          if product_row?
            product = Spree::Product.new
            if attributes['slug'].present?
              existing_product = product_scope.find_by(slug: attributes['slug'].strip.downcase)
              product = existing_product if existing_product.present?
            end
            skip_existing!(product)
            created = product.new_record?

            # Store is touched when the import completes
            Spree::Store.no_touching do
              product = assign_attributes_to_product(product)
              save_through_workflow!(product)
            end
            claim!(product) if created

            handle_tags(product) if attributes['tags'].present?
            if has_product_attributes?
              assign_custom_fields(product)
              handle_categories(product)
            end

            product
          else
            # For variant rows (with options), only look up the product
            if attributes['slug'].present?
              # An existing product is skipped with all its rows.
              product_scope.find_by!(slug: attributes['slug'].strip.downcase).tap { |product| skip_existing!(product) }
            else
              raise ActiveRecord::RecordNotFound, 'Product slug is required for variant rows'
            end
          end
        end

        # Which products this import may resolve an existing row onto.
        #
        # The import's own store's products, and for a seller's import only
        # that seller's. The ability cannot answer either: it grants
        # capability, never tenancy — a seller holding `write_products` gets
        # `can :manage, Spree::Product`, the whole class (see Spree::Ability),
        # and an admin of two stores reaches both. On the API that is safe because
        # the controller scope-fetches through `current_store` and
        # `current_seller`; a background row processor has no controller, so
        # the narrowing has to happen here or a CSV naming another store's or
        # seller's slug would edit their product.
        def product_scope
          scope = store.products.accessible_by(import.current_ability, :manage)
          seller.present? ? scope.where(seller_id: seller.id) : scope
        end

        # Imported rows pass the same :validate hook dashboard edits do — one
        # gate, so a store's product rules can't be sidestepped by uploading
        # a CSV. Attributes are already assigned, so the workflow gets the
        # dirty record and nothing more.
        def save_through_workflow!(product)
          result =
            if product.new_record?
              Spree.product_create_workflow.call(store: product.store, record: product)
            else
              Spree.product_update_workflow.call(product: product)
            end

          if result.failure?
            # A hook rejection carries its own errors, not the product's, so
            # copy them across — otherwise the failed row records an empty
            # validation_errors and the merchant sees no reason.
            rejection = result.error&.value
            if rejection.is_a?(ActiveModel::Errors) && product.errors.empty?
              rejection.each { |error| product.errors.add(error.attribute, error.message) }
            end

            raise ActiveRecord::RecordInvalid, product
          end

          product
        end

        def assign_attributes_to_product(product)
          if product.new_record?
            product.slug = attributes['slug']
            # Only an option-less row's SKU belongs to the product's own variant,
            # so process! updates that variant instead of creating a second one.
            # On a row that also carries options the SKU identifies that option
            # variant, which process! creates for itself.
            product.sku = attributes['sku'] if attributes['sku'].present? && options.empty?
            product.store = store
            # A seller's import creates the seller's products. Without this the
            # rows would land unowned — belonging to the store, invisible in the
            # seller's own panel and unattributable at commission time.
            product.seller = seller if seller.present?
            # Publish to the store's default channel so imported products surface
            # in the storefront.
            product.channels << store.default_channel if store.default_channel && product.channels.empty?
          end

          product.name = attributes['name'] if attributes['name'].present?
          product.description = attributes['description'] if attributes['description'].present?
          product.meta_title = attributes['meta_title'] if attributes['meta_title'].present?
          product.meta_description = attributes['meta_description'] if attributes['meta_description'].present?
          product.meta_keywords = attributes['meta_keywords'] if attributes['meta_keywords'].present?
          # A seller never reaches `active` by their own hand, so the CSV's
          # status column is ignored on a seller's import — otherwise
          # `status,active` would publish to the marketplace catalog with
          # nobody having looked at it, which is the hole the JSON endpoint
          # already closed (docs/plans/6.0-seller-product-submission.md).
          # Imported products land as `draft`; the seller submits each for
          # review afterwards.
          if attributes['status'].present? && seller.blank?
            product.status = to_spree_status(attributes['status'])
          end

          if attributes['product_type'].present?
            product_type = prepare_product_type
            product.product_type = product_type if product_type.present?
          end

          product
        end

        def prepare_product_type
          product_type_name = attributes['product_type'].strip
          cached_lookup(:product_type, product_type_name) do
            existing = Spree::ProductType.where(store_id: store.id).find_by(name: product_type_name)
            # A seller fills in a type's fields; they do not define types
            # (`product_types` is read-only for the seller audience). An
            # unknown name is ignored rather than created, so a CSV cannot
            # extend the marketplace's own vocabulary.
            next existing if seller.present?

            existing || Spree::ProductType.create!(name: product_type_name, store_id: store.id)
          end
        end

        # Named rather than referenced by id, like the tax category beside it —
        # a merchant's spreadsheet says "Large carton", not a prefixed id.
        def prepare_carton
          carton_name = attributes['carton'].strip
          cached_lookup(:carton_package_type, carton_name) do
            # A seller's import reaches their own cartons and the
            # marketplace's, ordered so their own row wins when both owners
            # named a carton the same way — a seller's spreadsheet means their
            # own measurements. An operator's import sees the marketplace's.
            store.package_types.cartons.available_to_seller(seller).
              order(Arel.sql('CASE WHEN seller_id IS NULL THEN 1 ELSE 0 END')).
              find_by(name: carton_name)
          end
        end

        def prepare_tax_category
          tax_category_name = attributes['tax_category'].strip
          cached_lookup(:tax_category, tax_category_name) do
            store.tax_categories.find_by(name: tax_category_name)
          end
        end

        def import_stock_location
          name = attributes['stock_location'].to_s.squish

          if name.blank?
            # A seller's goods never fall back to the marketplace's warehouse.
            location = cached_lookup(:default_stock_location) do
              store.stock_locations.where(seller_id: seller&.id).active.order_default.first ||
                (store.default_stock_location if seller.blank?)
            end
            return location || raise(ArgumentError, I18n.t('spree.product_import_no_stock_location'))
          end

          owner_ids = stock_location_owner_ids
          name_column = Spree::StockLocation.arel_table[:name]
          cached_lookup(:stock_location, owner_ids, name.downcase) do
            # A seller's stock goes to active locations only, as without a name.
            locations = store.stock_locations.where(seller_id: owner_ids)
            locations = locations.active if seller.present?
            locations.
              order(Arel.sql('CASE WHEN seller_id IS NULL THEN 1 ELSE 0 END')).
              find_by(name_column.lower.eq(Arel::Nodes::NamedFunction.new('LOWER', [Arel::Nodes.build_quoted(name)])))
          end || raise(ArgumentError, I18n.t('spree.product_import_unknown_stock_location', name: name))
        end

        # A seller reaches only their own locations — never the marketplace's
        # shelf. An operator reaches the marketplace's and, for a seller's
        # product, that seller's, whose own wins on a shared name as with cartons.
        def stock_location_owner_ids
          return [seller.id] if seller.present?

          [nil, product_scope.where(slug: attributes['slug'].to_s.strip.downcase).pick(:seller_id)].uniq
        end

        def prepare_option_value_variants
          return [] if options.empty?

          ActiveRecord::Base.no_touching do
            options.map do |option|
              option_type = find_or_create_option_type!(option[:option_name])
              option_value = find_or_create_option_value!(option_type, option[:option_value])

              # ensure product option types include new option type
              find_or_create_product_option_type!(option_type)

              Spree::OptionValueVariant.new(option_value: option_value)
            end
          end
        end

        # A row's options. An exported file often names the options only on
        # a product's first row, so a value with no name takes the name an
        # earlier row of the product gave in that position, or else the
        # product's option in that position once the product is known.
        def options
          return @options if @options

          resolved = OPTION_TYPES_COUNT.times.filter_map do |index|
            value = attributes["option#{index + 1}_value"]
            given = attributes["option#{index + 1}_name"].presence
            named_options[index] = given if given
            next if value.blank?

            name = given || product_option_name(index)
            next if name.blank?

            { index: index + 1, option_name: name, option_value: value }
          end
          @product ? (@options = resolved) : resolved
        end

        def option_values?
          OPTION_TYPES_COUNT.times.any? { |index| attributes["option#{index + 1}_value"].present? }
        end

        # Option names by position, as the product's rows in this file give
        # them. A product's rows run in order in one job (`group_column`).
        def named_options
          slug = attributes['slug'].to_s.strip.downcase
          return {} if slug.empty?

          import.row_lookup_cache[[:named_options, slug]] ||= {}
        end

        def product_option_name(index)
          return named_options[index] if named_options.key?(index)
          return file_option_names[index] if file_option_names.key?(index)
          return unless @product

          option_type = cached_lookup(:product_option_types, @product.id) do
            @product.product_option_types.order(:position).includes(:option_type).map(&:option_type)
          end[index]
          option_type && (option_type.label.presence || option_type.name)
        end

        # The option names earlier rows of this product give in the file. Read
        # from the stored rows when this job did not process them, as on a
        # retry of a failed variant row.
        def file_option_names
          slug_column = cached_lookup(:slug_file_column) { import.mappings.mapped.find_by(schema_field: 'slug')&.file_column }
          raw_slug = slug_column && row.data_json[slug_column].to_s
          return {} if raw_slug.blank?

          cached_lookup(:file_option_names, raw_slug.strip.downcase) do
            fragment = { slug_column => raw_slug }.to_json[1..-2]
            earlier = import.rows.where(row_number: ...row.row_number).
                      where(Spree::ImportRow.arel_table[:data].matches("%#{Spree::ImportRow.sanitize_sql_like(fragment)}%")).
                      order(:row_number).limit(OPTION_NAME_ROWS)
            earlier.each_with_object({}) do |earlier_row, names|
              earlier_row.association(:import).target = import
              schema = earlier_row.to_schema_hash
              OPTION_TYPES_COUNT.times { |index| names[index] ||= schema["option#{index + 1}_name"].presence }
            end.compact
          end
        end

        def variant_with_option_values(option_value_variants)
          wanted = option_value_variants.map(&:option_value_id).sort
          product.variants.includes(:option_value_variants).find do |variant|
            variant.option_value_variants.map(&:option_value_id).sort == wanted
          end
        end

        def option_values_differ?(variant, option_value_variants)
          variant.new_record? || variant.option_value_variants.map(&:option_value_id).sort != option_value_variants.map(&:option_value_id).sort
        end

        # Concurrent CSV imports can race when creating shared OptionTypes/OptionValues.
        # Recover the losing worker by re-fetching the peer's row whether the conflict
        # surfaces via the DB unique index (RecordNotUnique) or the AR uniqueness
        # validator (RecordInvalid with a :taken error on the relevant attribute).
        def find_or_create_option_type!(label)
          cached_lookup(:option_type, label) do
            begin
              store_option_types.with_name(label).first || store_option_types.create!(label: label)
            rescue ActiveRecord::RecordNotUnique, ActiveRecord::RecordInvalid => e
              raise unless uniqueness_conflict?(e, :name)

              store_option_types.with_name(label).first!
            end
          end
        end

        def store_option_types
          Spree::OptionType.for_store(store)
        end

        # A seller builds variants from the marketplace's option types and
        # values and never adds to them, so a name the store does not have
        # fails the row before the product is written. Rows of one product
        # repeat the same options, so the answer is cached per combination.
        def ensure_seller_options_exist!
          pairs = options.map { |option| [option[:option_name], option[:option_value]] }
          return if pairs.empty?

          unknown = cached_lookup(:unknown_seller_options, pairs) { Spree::OptionType.unknown_options(store, pairs) }.first
          return unless unknown

          raise ArgumentError, I18n.t('spree.product_import_unknown_option_type', name: unknown[:name]) unless unknown[:option_type]

          raise ArgumentError, I18n.t('spree.product_import_unknown_option_value',
                                      option_type: unknown[:option_type].label.presence || unknown[:option_type].name,
                                      value: unknown[:value])
        end

        def find_or_create_option_value!(option_type, label)
          cached_lookup(:option_value, option_type.id, label) do
            begin
              option_type.option_values.with_name(label).first || option_type.option_values.create!(label: label)
            rescue ActiveRecord::RecordNotUnique, ActiveRecord::RecordInvalid => e
              raise unless uniqueness_conflict?(e, :name)

              option_type.option_values.with_name(label).first!
            end
          end
        end

        def find_or_create_product_option_type!(option_type)
          cached_lookup(:product_option_type, product.id, option_type.id) do
            begin
              Spree::ProductOptionType.find_or_create_by!(product: product, option_type: option_type)
            rescue ActiveRecord::RecordNotUnique, ActiveRecord::RecordInvalid => e
              raise unless uniqueness_conflict?(e, :product_id)

              Spree::ProductOptionType.find_by!(product: product, option_type: option_type)
            end
          end
        end

        # RecordNotUnique is always a uniqueness conflict; RecordInvalid only when the
        # given attribute has a :taken error (other validation failures must propagate).
        def uniqueness_conflict?(error, attribute)
          error.is_a?(ActiveRecord::RecordNotUnique) || error.record.errors.where(attribute, :taken).any?
        end

        # Images always attach to the product, so blobs aren't duplicated
        # across variants. On an option row the image columns also link to
        # that row's variant, unless the file has a variant image column:
        # then they are the product's gallery and the variant image is that
        # column alone. A simple product's default variant keeps images
        # product-level.
        def handle_images(variant)
          option_row = options.any?
          link_variant_id = option_row && !variant_image_column_mapped? ? variant.id : nil
          variant_image = attributes['variant_image_src'].to_s.strip.presence if option_row
          gallery = gallery_images

          # A variant image that is also a gallery image is one job, so two
          # workers never save the same URL at once.
          gallery.each do |image|
            linked = image[:url] == variant_image ? variant.id : link_variant_id
            save_image_from_url(image[:url], position: image[:position], alt: image[:alt], variant_id: linked)
          end

          return if variant_image.nil? || gallery.any? { |image| image[:url] == variant_image }

          save_image_from_url(variant_image, variant_id: variant.id)
        end

        # The image columns with their alt text. A position applies to the
        # first image and the others follow it.
        def gallery_images
          start = attributes['image1_position'].to_s.strip
          start = start.match?(/\A\d+\z/) ? start.to_i : nil

          images = (1..IMAGE_COUNT).filter_map do |index|
            url = attributes["image#{index}_src"].to_s.strip
            next if url.blank?

            { url: url, alt: attributes["image#{index}_alt"].to_s.strip.presence, position: start && (start + index - 1) }
          end
          images.uniq { |image| image[:url] }
        end

        def save_image_from_url(url, position: nil, alt: nil, variant_id: nil)
          media = { position: position, alt: alt, variant_id: variant_id, skip_events: import.preferred_skip_events || nil }
          Spree::Imports::SaveImageJob.perform_later(product.id, url, media.compact)
        end

        def variant_image_column_mapped?
          cached_lookup(:variant_image_column_mapped) do
            import.mappings.mapped.any? { |mapping| mapping.schema_field == 'variant_image_src' }
          end
        end

        def has_product_attributes?
          (%w[name status description] + CATEGORY_FIELDS).any? { |key| attributes[key].present? }
        end

        # Tags are tenanted to the store (`acts_as_taggable_tenant :store_id`),
        # so a seller typing one adds a term to the marketplace's shared
        # vocabulary rather than labelling their own product — which is why the
        # seller products endpoint does not permit them either.
        def handle_tags(product)
          return if seller.present?
          return Spree::Imports::AssignTagsJob.perform_now(product.id, attributes['tags']) if import.preferred_inline

          Spree::Imports::AssignTagsJob.perform_later(product.id, attributes['tags'])
        end

        # How a product is filed is the marketplace's own merchandising, and
        # this job *creates* the categories it cannot find. `categories` has no
        # seller audience in the permission catalog at all.
        def handle_categories(product)
          return if seller.present?
          return unless category_columns_mapped?

          names = prepare_taxon_pretty_names
          return Spree::Imports::CreateCategoriesJob.perform_now(product.id, store.id, names) if import.preferred_inline

          Spree::Imports::CreateCategoriesJob.perform_later(product.id, store.id, names)
        end

        def prepare_taxon_pretty_names
          CATEGORY_FIELDS.map { |field| attributes[field] }.compact_blank.map(&:strip).uniq
        end

        # A blank category cell means "file this product under nothing", and
        # CreateCategoriesJob assigns the list wholesale to honour that. A file
        # that carries no category columns at all means something different —
        # it simply doesn't speak about categories — so without this a Shopify
        # export, or any spreadsheet that omits them, would unfile every
        # product it touched.
        def category_columns_mapped?
          cached_lookup(:category_columns_mapped) do
            import.mappings.mapped.any? { |mapping| CATEGORY_FIELDS.include?(mapping.schema_field) }
          end
        end

        def to_spree_status(status)
          case status.strip.downcase
          when 'active'
            'active'
          when 'draft'
            'draft'
          when 'archived'
            'archived'
          else
            'draft'
          end
        end
      end
    end
  end
end
