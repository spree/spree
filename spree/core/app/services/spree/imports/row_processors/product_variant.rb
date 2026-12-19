module Spree
  module Imports
    module RowProcessors
      class ProductVariant < Base
        self.writes_custom_fields = true

        OPTION_TYPES_COUNT = 3
        # Written onto the variant as given, when the row has a value.
        VARIANT_ATTRIBUTES = %w[
          sku cost_price weight weight_unit height width depth dimensions_unit track_inventory hs_code
          country_of_origin customs_description units_per_carton carton_weight cartons_per_pallet
        ].freeze
        # How many new option values one seller's import may add, so a wrongly
        # mapped column, such as SKU mapped to a value, cannot fill the
        # marketplace's shared list.
        MAX_ADDED_OPTION_VALUES = Spree::OptionAdditions::MAX_ADDED
        CATEGORY_FIELDS = %w[category1 category2 category3].freeze
        # Written as plain decimals ("16.50"): the models store text as sent,
        # and "1,599.99" or "16,50" would otherwise be saved as 1 or 16.
        DECIMAL_FIELDS = %w[price compare_at_price cost_price weight height width depth carton_weight].freeze
        # What the seller products endpoint refuses: a seller reaches `active`
        # only through review; tags, categories and the tax category are the
        # marketplace's; and image URLs would make the server fetch an address
        # the seller chose. Custom fields are left out by prefix below.
        self.seller_withheld_fields = (%w[status tags tax_category image1_src image2_src image3_src collections] + CATEGORY_FIELDS).freeze

        def initialize(row, **)
          super
          ensure_decimals!
          @store = row.store
          @seller = import.seller
          if seller.present?
            @attributes = attributes.except(*seller_withheld_fields).reject { |column, _| column.to_s.start_with?('custom_field.') }
            ensure_seller_options_exist!
          end
          releasing_option_values_on_failure do
            # Before the product is saved: rows are not wrapped in a transaction,
            # so an unknown location must fail the row with nothing written.
            @stock_location = import_stock_location if attributes['inventory_count'].present?
            @product = ensure_product_exists
          end
        end

        attr_reader :product, :store, :seller, :stock_location

        def process!
          variant = releasing_option_values_on_failure { prepare_variant }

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

        # Up to and including the save of the row's options: a row that fails
        # here adds none, so it gives back what it reserved.
        def prepare_variant
          variant = if attributes['sku'].present?
                      product.variants.where(
                        Spree::Variant.arel_table[:sku].lower.eq(attributes['sku'].strip.downcase)
                      ).first || product.variants.new
                    elsif options.empty?
                      product.default_variant
                    else
                      product.variants.new
                    end

          VARIANT_ATTRIBUTES.each do |field|
            variant.public_send(:"#{field}=", attributes[field]) if attributes[field].present?
          end

          if attributes['carton'].present?
            carton = prepare_carton
            variant.carton_package_type = carton if carton.present?
          end

          if attributes['tax_category'].present?
            tax_category = prepare_tax_category
            variant.tax_category = tax_category if tax_category.present?
          end

          # The row's new options and its variant are saved together, so a
          # row refused here, for a taken SKU say, adds no options.
          ApplicationRecord.transaction do
            variant.option_value_variants = prepare_option_value_variants if options.any?
            variant.save!
          end
          settle_option_values!
          variant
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
          options.empty? || has_product_attributes?
        end

        def ensure_product_exists
          if product_row?
            product = Spree::Product.new
            if attributes['slug'].present?
              existing_product = product_scope.find_by(slug: attributes['slug'].strip.downcase)
              product = existing_product if existing_product.present?
            end

            # Resolved before the product is saved, so a collection that
            # cannot be created fails the row before it writes anything.
            collections = attributes['collections'].present? ? resolve_collections : []

            # Store is touched when the import completes
            Spree::Store.no_touching do
              product = assign_attributes_to_product(product)
              save_through_workflow!(product)
            end

            handle_tags(product) if attributes['tags'].present?
            Spree::Collections::AddProducts.call(collections: collections, products: [product]) if collections.present?
            if has_product_attributes?
              assign_custom_fields(product)
              handle_categories(product)
            end

            product
          else
            # For variant rows (with options), only look up the product
            if attributes['slug'].present?
              product_scope.find_by!(slug: attributes['slug'].strip.downcase)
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

        def options
          @options ||= begin
            options = []

            OPTION_TYPES_COUNT.times.map do |index|
              next if attributes["option#{index + 1}_name"].blank?
              next if attributes["option#{index + 1}_value"].blank?

              options << {
                index: index + 1,
                option_name: attributes["option#{index + 1}_name"],
                option_value: attributes["option#{index + 1}_value"]
              }
            end

            options
          end
        end

        # Through the same service as a product save, which also recovers
        # from a name another import has just created.
        def find_or_create_option_type!(label)
          cached_option(:option_type, label) { option_additions.add_option_type(label: label).first }
        end

        # Read afresh for each row: a group of rows shares one import, so a
        # setting staff narrowed or a seller they suspended mid-import would
        # otherwise still allow additions.
        def option_additions
          @option_additions ||= Spree::OptionAdditions.new(store: Spree::Store.find(store.id),
                                                           seller: seller && Spree::Seller.with_deleted.find(seller.id))
        end

        # What a seller may add follows the store's setting, so a name the
        # rule refuses fails the row before the product is written. Rows of
        # one product repeat the same options, so the answer is cached per
        # combination until this import adds an option.
        def ensure_seller_options_exist!
          pairs = options.map { |option| [option[:option_name], option[:option_value]] }
          return if pairs.empty?

          # Keyed by the level read for this row, so a narrowed setting is not
          # answered from an earlier row's check.
          check = cached_lookup(:seller_option_refusals, [option_additions.level, pairs]) do
            unknown = option_additions.unknown(pairs)
            { refusals: option_additions.refusals(pairs, unknown: unknown), added: unknown.size }
          end
          refusal = check[:refusals].first
          raise ArgumentError, I18n.t("spree.product_import_#{refusal[:code]}", **refusal[:options]) if refusal
          return if reserve_added_option_values(check[:added])
          # The cached count may name values another job has added since.
          return if reserve_added_option_values(option_additions.unknown(pairs).size)

          raise ArgumentError, I18n.t('spree.product_import_option_value_limit', count: MAX_ADDED_OPTION_VALUES)
        end

        # Counted on the import before anything is written, so a row over the
        # limit leaves no product behind. Atomic because each product's rows
        # run in their own job: a count held in memory would allow the limit
        # per product. Outside the row's transaction, so concurrent jobs never
        # wait on the import row.
        #
        # @return [Boolean] whether the count fits under the limit
        def reserve_added_option_values(count)
          return true if count.zero?

          reserved = Spree::Import.where(id: import.id).
                     where('added_option_values_count + ? <= ?', count, MAX_ADDED_OPTION_VALUES).
                     update_all(['added_option_values_count = added_option_values_count + ?', count])
          return false if reserved.zero?

          @reserved_option_values = count
          true
        end

        # A row that fails before its options are saved gives its count back,
        # so fixing and retrying it does not count the same values twice.
        def releasing_option_values_on_failure
          yield
        rescue StandardError
          settle_option_values!
          raise
        end

        # Gives back what this row reserved but did not add: another import
        # added it first, or the row's transaction rolled back. Read from the
        # database, so values a commit kept stay counted even when something
        # after the commit failed.
        def settle_option_values!
          unused = @reserved_option_values.to_i - Spree::OptionValue.where(id: @added_option_value_ids.to_a).count
          # Negative when the row added a value it counted as known, because
          # staff removed it in between: that one is charged too.
          unless unused.zero?
            Spree::Import.where(id: import.id).
              update_all(['added_option_values_count = added_option_values_count - ?', unused])
          end
          @reserved_option_values = 0
        end

        def find_or_create_option_value!(option_type, label)
          cached_option(:option_value, option_type.id, label) do
            option_value = option_additions.add_option_value(option_type, label: label).first
            (@added_option_value_ids ||= []) << option_value.id if option_value.previously_new_record?
            option_value
          end
        end

        # Like `cached_lookup`, but a record this row created is kept only once
        # the row's transaction commits: a row refused later rolls it back.
        def cached_option(*key)
          cache = import.row_lookup_cache
          return cache[key] if cache.key?(key)

          record = yield
          return cache[key] = record unless record.previously_new_record?

          ActiveRecord.after_all_transactions_commit do
            cache[key] = record
            cache.delete_if { |cached_key, _| cached_key.first == :seller_option_refusals }
          end
          record
        end

        def find_or_create_product_option_type!(option_type)
          cached_option(:product_option_type, product.id, option_type.id) do
            begin
              # A savepoint: PostgreSQL refuses every statement after a failed one in the row's transaction.
              Spree::ProductOptionType.transaction(requires_new: true) do
                Spree::ProductOptionType.find_or_create_by!(product: product, option_type: option_type)
              end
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

        def handle_images(variant)
          image_urls = [
            attributes['image1_src'],
            attributes['image2_src'],
            attributes['image3_src'],
          ].compact.map(&:strip).compact_blank.uniq

          return if image_urls.empty?

          # Always attach to the product so blobs aren't duplicated across
          # variants. For option rows, pass the variant id so the job links the
          # resulting product-level asset to that variant via VariantMedia; a
          # simple product's default variant keeps images product-level.
          link_variant_id = options.empty? ? nil : variant.id

          image_urls.each do |image_url|
            Spree::Images::SaveFromUrlJob.perform_later(
              product.id,
              'Spree::Product',
              image_url,
              nil,
              nil,
              link_variant_id
            )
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

        # Comma-separated names, each finding a collection of the store or
        # creating a manual one. Additive: the product leaves no collection
        # the cell does not name, and a blank cell changes nothing.
        #
        # @return [Array<Spree::Collection>]
        def resolve_collections
          # The column is collection curation, so the credential that started
          # the import must allow it, beyond the products write it needed.
          return [] if seller.present? || !import.permitted?('write_collections')

          names = attributes['collections'].split(',').map(&:squish).compact_blank.uniq(&:downcase)
          # Through the importer's permissions, as the bulk "Add to collection"
          # action: a collection they may not update is not filled, and a
          # missing one is created only by someone who may create collections.
          names.filter_map do |name|
            cached_lookup(:collection, name.downcase) do
              find_collection(name) || (create_collection(name) if may_create_collections?)
            end
          end
        end

        def find_collection(name)
          store.collections.accessible_by(import.current_ability, :update).
            find_by(Spree::Collection.arel_table[:name].lower.eq(name.downcase))
        end

        def may_create_collections?
          import.current_ability.can?(:create, Spree::Collection)
        end

        # Another group's job may create the same collection first; the
        # lookup then finds the one it made.
        def create_collection(name)
          result = Spree.collection_create_workflow.call(store: store, attributes: { name: name })
          return result.value if result.success?

          find_collection(name) || raise(ArgumentError, result.error.to_s)
        rescue ActiveRecord::RecordNotUnique
          # Both jobs passed the uniqueness check; the database kept one.
          find_collection(name) || raise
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
