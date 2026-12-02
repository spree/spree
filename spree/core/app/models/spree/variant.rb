module Spree
  class Variant < Spree.base_class
    has_prefix_id :variant

    acts_as_paranoid
    acts_as_list scope: :product

    include Spree::MemoizedData
    include Spree::HasCustomFields
    include Spree::Metadata
    include Spree::CanonicalDecimals
    include Spree::HasExternalReferences
    include Spree::Searchable
    include Spree::StorePreferences
    include Spree::HasStatus

    publishes_lifecycle_events
    publishes_events :activated, :approved, :archived, :drafted, :proposed, :rejected

    MEMOIZED_METHODS = %w(in_stock on_sale backorderable tax_category tax_category_id options_text compare_at_price)

    # Where this row sits in the marketplace review lifecycle. The same
    # vocabulary a product uses, so the two never diverge
    # (docs/plans/6.0-seller-master-catalog-listings.md, Decision 3).
    #
    # `active` is the default because that is what an unreviewed row is: a
    # first-party variant and a variant on a seller's own product are covered
    # by their product's review, not by one of their own. Only an offer — a
    # seller's row on a master product — is created `draft` and goes through
    # Variants::Propose.
    has_status :draft, :proposed, :active, :rejected, :archived, default: :active

    # Reaching `proposed` is a seller submitting and reaching `rejected` is an
    # operator deciding, so neither is ever a value to assign — the controllers
    # drop them from a payload and the workflows are the only way in.
    REVIEW_STATUSES = %w[proposed rejected].freeze

    # Every status a row can hold and still be the seller's live listing,
    # plus the NULL a row written before the status backfill carries. Asked
    # for positively because SQL calls NULL unknown rather than unequal, so
    # `where.not(status: 'archived')` silently drops those rows.
    UNARCHIVED_STATUSES = (%w[draft proposed active rejected] + [nil]).freeze

    DIMENSION_UNITS = %w[mm cm in ft]
    WEIGHT_UNITS = %w[g kg lb oz]

    # What a buyer is quoted in. Stored quantities are units at every level;
    # this only changes the vocabulary a storefront presents.
    PURCHASE_UNITS = %w[unit carton]

    belongs_to :product, -> { with_deleted }, touch: true, class_name: 'Spree::Product', inverse_of: :variants
    belongs_to :tax_category, class_name: 'Spree::TaxCategory', optional: true
    # The carton this variant is packed into. Geometry lives on the shared
    # row; how many units fit and what a packed carton weighs stay here.
    belongs_to :carton_package_type, class_name: 'Spree::PackageType', optional: true,
               inverse_of: :variants
    # Which seller sells this variant. Nil is the operator's own listing, and
    # on a product whose seller owns every variant the product answers instead
    # — see #resolved_seller_id. Several sellers on one product is the whole point: two
    # of them are two variant rows, so their stock, prices and line-item
    # attribution are separate by construction.
    belongs_to :seller, class_name: 'Spree::Seller', optional: true
    # Nil defers to the product, exactly as tax_category does.
    belongs_to :delivery_profile, class_name: 'Spree::DeliveryProfile', optional: true

    # The review trail for this row, when it is a seller's offer on a master
    # product. Append-only, the latest row live — the same shape and the same
    # table as a product's, since the decision being recorded is the same one
    # (docs/plans/6.0-seller-master-catalog-listings.md, Decision 3).
    # Kept when the offer is deleted: the trail is the record of who decided
    # what, and a soft-deleted variant can come back.
    has_many :submissions, class_name: 'Spree::ProductSubmission', dependent: nil, inverse_of: :variant

    delegate :name, :name=, :description, :slug, :available_on, :make_active_at, :product_type_id,
             :meta_description, :meta_keywords, :product_type, :store_id, to: :product

    normalizes :sku, with: ->(value) { value&.to_s&.strip }
    normalizes :hs_code, with: ->(value) { value&.to_s&.gsub(/[^0-9]/, '') }
    normalizes :country_of_origin, with: ->(value) { value&.to_s&.strip&.upcase }

    # we need to have this callback before any dependent: :destroy associations
    # https://github.com/rails/rails/issues/3458
    before_destroy :ensure_not_in_complete_orders
    after_destroy :remove_line_items_from_incomplete_orders

    # Terms stated for this variant go with it. Nothing below the cart layer
    # reads them, but a row pointing at a destroyed variant would resolve for
    # nobody and count against the agreement's overrides forever.
    has_many :catalog_quantity_rules, class_name: 'Spree::CatalogQuantityRule',
                                      dependent: :destroy, inverse_of: :variant

    with_options inverse_of: :variant do
      has_many :fulfillment_items, class_name: 'Spree::FulfillmentItem'
      has_many :line_items
      has_many :stock_levels, class_name: 'Spree::StockLevel', dependent: :destroy, autosave: true
    end
    has_many :inventory_units, class_name: 'Spree::FulfillmentItem', inverse_of: :variant, deprecated: true

    has_many :orders, through: :line_items
    with_options through: :stock_levels do
      has_many :stock_locations
      has_many :stock_movements
      has_many :stock_reservations
    end

    has_many :option_value_variants, class_name: 'Spree::OptionValueVariant', dependent: :destroy
    has_many :option_values, through: :option_value_variants, dependent: :destroy, class_name: 'Spree::OptionValue'

    has_many :images, -> { order(:position) }, as: :viewable, dependent: :destroy, class_name: 'Spree::Media'

    has_many :variant_media, class_name: 'Spree::VariantMedia', dependent: :destroy
    # Order through the asset's product-level position so a variant's gallery
    # follows whatever ordering the merchant set on the product. There's no
    # per-variant reordering — link/unlink only.
    has_many :associated_media,
             -> { order(Spree::Media.arel_table[:position].asc) },
             through: :variant_media, source: :asset, class_name: 'Spree::Media'

    belongs_to :primary_media, class_name: 'Spree::Media', optional: true, foreign_key: :primary_media_id

    # The variant's own image, or its product's when it has none — the
    # picture a list row shows for it.
    #
    # @return [Spree::Media, nil]
    def thumbnail
      primary_media || product&.primary_media
    end

    has_many :prices,
             class_name: 'Spree::Price',
             dependent: :destroy,
             inverse_of: :variant,
             autosave: true

    has_many :wishlist_items, class_name: 'Spree::WishlistItem', dependent: :destroy
    has_many :wished_items, class_name: 'Spree::WishlistItem', inverse_of: :variant, deprecated: true

    has_many :digital_assets, class_name: 'Spree::DigitalAsset', dependent: :destroy
    has_many :digitals, class_name: 'Spree::DigitalAsset', deprecated: true

    before_validation :set_cost_currency
    before_validation :apply_pending_options, if: :pending_options?
    before_validation :apply_pending_stock_levels, if: :pending_stock_levels?

    validates :cost_price, numericality: { greater_than_or_equal_to: 0, allow_nil: true }
    # Uniqueness is scoped to the seller — see #validate_sku_uniqueness. Written
    # by hand rather than as a `scope:` option because the seller is resolved
    # (the variant's own, else its product's) and the built-in validator reads
    # the raw column, which would let two sellers who each own a whole product
    # collide.
    validate :validate_sku_uniqueness, if: -> { sku.present? && !disable_sku_validation? }

    # Both guards catch raw prefixed-id assignment as well as association
    # writes, the way the same pair does on Product: a seller or a shipping
    # configuration from another store must never be reachable by id.
    validate :seller_must_belong_to_store, if: -> { will_save_change_to_seller_id? }
    validate :delivery_profile_must_belong_to_store, if: -> { will_save_change_to_delivery_profile_id? }
    validate :carton_package_type_must_belong_to_store, if: -> { will_save_change_to_carton_package_type_id? }

    # On an owned product the variant's own seller and profile columns carry
    # no meaning — every variant is the product's seller's and ships as the
    # product does — so they are kept blank rather than validated. A client
    # that reads a resolved `seller_id` and writes it straight back therefore
    # changes nothing, and the storefront never has to know which mode it is
    # in. Only a variant on a master product keeps what it is given.
    before_validation :blank_owned_product_overrides

    validates :dimensions_unit, inclusion: { in: DIMENSION_UNITS }, allow_blank: true
    validates :weight_unit, inclusion: { in: WEIGHT_UNITS }, allow_blank: true

    validates :backorder_limit, numericality: { only_integer: true, greater_than_or_equal_to: 0, allow_nil: true }

    # Base purchasing rules. Blank means unrestricted, so the columns start
    # empty and every existing variant keeps buying one at a time.
    validates :minimum_order_quantity, numericality: { only_integer: true, greater_than: 0, allow_nil: true }
    validates :order_multiple, numericality: { only_integer: true, greater_than: 0, allow_nil: true }
    validates :units_per_carton, numericality: { only_integer: true, greater_than: 0, allow_nil: true }
    validates :cartons_per_pallet, numericality: { only_integer: true, greater_than: 0, allow_nil: true }
    validates :carton_weight, numericality: { greater_than: 0, allow_nil: true }
    validate :carton_package_type_is_a_carton
    validates :purchase_unit, inclusion: { in: PURCHASE_UNITS }, allow_blank: true

    # Both are data errors the merchant should hear about while editing, not
    # discover through a customer complaint: an order multiple that straddles
    # carton boundaries can never be shipped whole, and quoting cartons
    # without saying how many units one holds leaves the storefront no way to
    # render the offer.
    validate :order_multiple_fits_cartons
    validate :carton_purchase_unit_has_divisor

    # Customs classification. Optional everywhere — only an international
    # shipment or a duties provider needs it, and each raises its own error
    # when it does. Carriers reject an HS code outside 6..13 digits, so the
    # format is checked here rather than at the label counter.
    validates :hs_code, format: { with: /\A\d{6,13}\z/ }, allow_blank: true
    validates :country_of_origin, format: { with: /\A[A-Z]{2}\z/ }, allow_blank: true

    after_create :create_stock_levels
    after_commit :clear_line_items_cache, on: :update

    after_save :create_default_stock_level, unless: :track_inventory?
    after_update_commit :handle_track_inventory_change

    # The count a shopper reads, so it follows the rows on sale: an offer
    # nobody approved must neither add a picker nor reveal that it exists.
    after_create :increment_product_variant_count, if: :active?
    after_update :adjust_product_variant_count, if: :saved_change_to_status?
    after_destroy :decrement_product_variant_count, if: :active?

    scope :in_stock, -> { left_joins(:stock_levels).where("#{Spree::Variant.table_name}.track_inventory = ? OR (#{Spree::StockLevel.table_name}.count_on_hand - #{Spree::StockLevel.table_name}.allocated_count) > ?", false, 0) }
    scope :backorderable, -> { left_joins(:stock_levels).where(Spree::StockLevel.table_name => { backorderable: true }) }
    scope :in_stock_or_backorderable, -> { in_stock.or(backorderable) }

    # The variants a storefront option filter matches and counts. The rules
    # +Product.available+ (a base price, unless the store lists products
    # without one) and +Product.in_stock+ apply to a product as a whole, so a
    # value carried only by an unpriced, sold-out or discontinued variant
    # would otherwise offer the shopper a product they cannot buy in it.
    #
    # @param currency [String, nil] defaults to the current currency
    # @param in_stock [Boolean] whether the shopper asked for in-stock products
    # @param store [Spree::Store, nil] whose price setting applies
    # @return [ActiveRecord::Relation<Spree::Variant>]
    def self.for_option_filters(currency = nil, in_stock: false, store: Spree::Current.store)
      scope = not_discontinued

      unless Spree::StorePreferences.read(store, :show_products_without_price)
        priced = for_currency_and_available_price_amount(currency || Spree::Current.currency)
        scope = scope.where(id: priced.select(:id))
      end

      scope = scope.where(id: in_stock_or_backorderable.select(:id)) if in_stock
      scope
    end

    # Variants one warehouse could actually send: it holds a level for them
    # with something available on it. Written for the transfer form's picker,
    # which would otherwise offer SKUs the source has none of — and
    # `MarkInTransit` refuses those per line, once the van is supposedly
    # loaded and the merchant has moved on.
    #
    # Untracked variants are excluded on purpose, unlike `in_stock`: a
    # transfer moves counted units, and the ship guard would refuse them too.
    #
    # Takes a prefixed or a raw id — a ransackable scope decodes its own
    # argument, since the controller only decodes keys carrying a predicate
    # suffix.
    scope :available_at_stock_location, ->(stock_location) {
      levels = Spree::StockLevel.table_name
      # Decoded against the stock location's own prefix, so another model's ID
      # cannot resolve to a warehouse whose numeric payload happens to match.
      # Anything that is neither that nor a raw id selects nothing rather than
      # reaching the database, where a non-numeric value raises on PostgreSQL.
      location_id = Spree::StockLocation.decode_own_prefixed_id(stock_location)
      location_id ||= stock_location if stock_location.to_s.match?(/\A\d+\z/)

      next none if location_id.blank?

      joins(:stock_levels).
        where(levels => { stock_location_id: location_id }).
        where("#{levels}.count_on_hand - #{levels}.allocated_count > ?", 0)
    }

    scope :eligible, -> { all }

    # Variants whose *resolved* seller is the given one: their own column when
    # set, otherwise their product's. Passing nil selects first-party listings,
    # which on a store with no sellers is the whole catalog.
    scope :for_seller, lambda { |seller|
      seller_id = seller.respond_to?(:id) ? seller.id : seller
      own = arel_table[:seller_id]
      products = Spree::Product.arel_table[:seller_id]

      relation = joins(:product)
      if seller_id.nil?
        relation.where(own.eq(nil).and(products.eq(nil)))
      else
        relation.where(own.eq(seller_id).or(own.eq(nil).and(products.eq(seller_id))))
      end
    }

    scope :not_discontinued, lambda {
      where(
        arel_table[:discontinue_on].eq(nil).or(
          arel_table[:discontinue_on].gteq(Time.current.beginning_of_minute)
        )
      )
    }

    scope :not_deleted, -> { where("#{Spree::Variant.quoted_table_name}.deleted_at IS NULL") }

    # The variants of a product relation, as a subquery. Unordered, because a
    # listing's sort would otherwise land inside the IN.
    scope :for_products, ->(products) { where(product_id: products.reorder(nil).select(Spree::Product.arel_table[:id])) }

    # Variants the shop sells in this currency. Base prices only: a price
    # list's rows are what one audience pays under an agreement, and a ladder
    # holds several rows for one variant, so a contract-only variant is not
    # available to everyone (docs/plans/6.0-volume-pricing.md).
    scope :for_currency_and_available_price_amount, lambda { |currency = nil|
      currency ||= Spree::Store.default.default_currency
      joins(:prices).
        where(Spree::Price.table_name => { currency: currency, price_list_id: nil }).
        where("#{Spree::Price.table_name}.amount IS NOT NULL").distinct
    }

    # NOTE: this deliberately keeps its pre-6.0 meaning — sellable in a
    # currency — and is NOT the status scope `has_status` generates. The two
    # would collide on the name, and this one has callers throughout the
    # storefront, so the status filter is `with_status('active')` instead.
    # Anything wanting "on sale AND approved" wants both.
    scope :active, lambda { |currency = nil|
      not_discontinued.not_deleted.
        for_currency_and_available_price_amount(currency)
    }

    # Variants a shopper may see: approved, or first-party (which is approved
    # by construction). The status half of the pair above, named apart from it
    # so neither meaning is ever ambiguous
    # (docs/plans/6.0-seller-master-catalog-listings.md, Decision 3).
    scope :listed, -> { where(status: 'active') }

    # Two-sided, so the operator's filter can ask for either; see
    # Spree::Base.ransack_flag.
    scope :offers, lambda { |*values|
      case Spree::Base.ransack_flag(*values)
      when true then where.not(seller_id: nil)
      when false then where(seller_id: nil)
      else all
      end
    }

    scope :with_option_value, lambda { |option_name, option_value|
      # Option types are per store, so two stores may each define `size`;
      # narrow to the store in context so a filter never matches another
      # store's values.
      option_types = OptionType.where(name: option_name)
      option_types = option_types.where(store_id: Spree::Current.store.id) if Spree::Current.store
      option_type_ids = option_types.ids
      return none if option_type_ids.empty?

      joins(:option_values).where(Spree::OptionValue.table_name => { name: option_value, option_type_id: option_type_ids })
    }

    scope :with_digital_assets, -> { joins(:digital_assets) }

    # Free-text variant search: SKU, parent product name, and any
    # option-value presentation (e.g. "Red", "XL"). The 3-char floor
    # keeps single-letter queries from triggering a full scan.
    def self.search(query)
      return none if query.blank? || query.length < 3

      conditions = [
        search_condition(self, :sku, query),
        search_condition(Spree::OptionValue, :label, query),
      ]

      if Spree.use_translations?
        translation_table = Product::Translation.arel_table.alias(Product.translation_table_alias)
        sanitized = sanitize_query_for_search(query)
        conditions << translation_table[:name].lower.matches("%#{sanitized}%", '\\')
      else
        conditions << search_condition(Spree::Product, :name, query)
      end

      relation = joins(:product).left_joins(:option_values)
      relation = relation.join_translation_table(Product) if Spree.use_translations?
      relation.where(conditions.reduce(:or)).distinct
    end

    # A blank value leaves these as they were rather than clearing them.
    canonical_decimals :cost_price, places: Spree::Money::Rounding::UNIT_PRICE_DECIMALS, ignore_blank: true
    canonical_decimals :weight, :depth, :width, :height, places: nil, ignore_blank: true

    accepts_nested_attributes_for(
      :stock_levels,
      reject_if: ->(attributes) { attributes['stock_location_id'].blank? || attributes['count_on_hand'].blank? },
      allow_destroy: false
    )

    accepts_nested_attributes_for(
      :prices,
      reject_if: ->(attributes) { attributes['currency'].blank? || attributes['amount'].blank? },
      allow_destroy: true
    )

    accepts_nested_attributes_for(
      :option_value_variants,
      reject_if: ->(attributes) { attributes['option_value_id'].blank? },
      allow_destroy: false
    )

    self.whitelisted_ransackable_associations = %w[option_values product tax_category prices seller]
    # `seller_id` and `delivery_profile_id` are deliberately absent: they are
    # the raw columns, nil on every variant that inherits from its product —
    # so "filter by seller" against them would silently miss the inheritors,
    # which on a single-owner catalog is all of them. Server-side callers
    # narrow by seller with the `for_seller` scope, which resolves the way
    # `resolved_seller` does; a client-facing filter needs an endpoint that
    # applies it, not an allowlist entry that quietly answers a different
    # question.
    self.whitelisted_ransackable_attributes = %w[status
                                                 weight depth width height sku discontinue_on cost_price cost_currency track_inventory
                                                 deleted_at product_id hs_code country_of_origin
                                                 minimum_order_quantity order_multiple purchase_unit units_per_carton
                                                 carton_package_type_id carton_weight cartons_per_pallet]
    self.whitelisted_ransackable_scopes = %i(product_name_or_sku_cont search_by_product_name_or_sku search
                                             available_at_stock_location offers)
    self.ransackable_scope_types = { 'available_at_stock_location' => 'id', 'offers' => 'boolean' }

    # `offers` casts its own value; see Spree::Base.ransack_flag.
    def self.ransackable_scopes_skip_sanitize_args
      super | %w[offers]
    end
    self.private_ransackable_attributes = { store: %w[cost_price cost_currency deleted_at] }

    def self.product_name_or_sku_cont(query)
      sanitized_query = ActiveRecord::Base.sanitize_sql_like(query.to_s.downcase.strip)
      query_pattern = "%#{sanitized_query}%"
      sku_condition = arel_table[:sku].lower.matches(query_pattern)

      if Spree.use_translations?
        translation_arel_table = Product::Translation.arel_table.alias(Product.translation_table_alias)[:name]
        product_name_condition = translation_arel_table.lower.matches(query_pattern)

        joins(:product).
          join_translation_table(Product).
          where(product_name_condition.or(sku_condition))
      else
        product_name_condition = Product.arel_table[:name].lower.matches(query_pattern)
        joins(:product).where(product_name_condition.or(sku_condition))
      end
    end

    def self.search_by_product_name_or_sku(query)
      product_name_or_sku_cont(query)
    end

    # Returns the human name of the variant.
    # @return [String] the human name of the variant
    def human_name
      @human_name ||= option_values.
                      joins(option_type: :product_option_types).
                      merge(product.product_option_types).
                      reorder('spree_product_option_types.position').
                      pluck(:label).join('/')
    end

    # Returns true if the variant is available.
    #
    # A row still in review, sent back, or taken down is not: an offer a
    # seller has not submitted must not be buyable, and one the marketplace
    # turned down must stop being. Checking it here reaches the cart, the buy
    # box and every purchasability rollup at once
    # (docs/plans/6.0-seller-master-catalog-listings.md, Decision 3).
    #
    # @return [Boolean] true if the variant is available
    def available?
      active? && !discontinued? && product.available?
    end

    # Returns true if the variant is sold as a pre-order: the product is active
    # and not deleted, the variant is flagged preorderable and not discontinued,
    # and the "ships by" date is open-ended or still in the future.
    # Pre-order relaxes only the publish-date embargo, not the rest of the
    # availability rules. Like backorder, a pre-order can make the variant
    # purchasable beyond on-hand stock; the oversell cap is +backorder_limit+
    # (empty ⇒ unlimited), and it adds the ship-by promise.
    # @return [Boolean] true if the variant is a pre-order
    def preorder?
      active? && !discontinued? && preorderable? && product.active? && !product.deleted? &&
        (preorder_ships_at.nil? || preorder_ships_at > Time.current)
    end

    # Returns true if the variant is in stock or backorderable.
    # @return [Boolean] true if the variant is in stock or backorderable
    def in_stock_or_backorderable?
      self.class.in_stock_or_backorderable.exists?(id: id)
    end

    # Returns tax category for Variant
    # @return [Spree::TaxCategory]
    def tax_category
      @tax_category ||= if self[:tax_category_id].nil?
                          product.tax_category
                        else
                          # The association, so a page of variants loads its
                          # categories together; one deleted since it was
                          # assigned no longer counts.
                          own = super
                          own.nil? || own.destroyed? || own.try(:deleted?) ? product.tax_category : own
                        end
    end

    # Returns tax category ID for Variant
    # @return [Integer]
    def tax_category_id
      @tax_category_id ||= if self[:tax_category_id].nil?
                             product.tax_category_id
                           else
                             self[:tax_category_id]
                           end
    end

    # Who sells this variant. Two modes, and they never mix:
    #
    # * An OWNED product (`product.seller_id` set) — every variant is that
    #   seller's, by definition. No other seller can create a variant here, so
    #   the variant's own column is meaningless and is kept blank.
    # * A MASTER product (`product.seller_id` nil) — the shared catalog. This
    #   is the only place `variant.seller_id` means anything: several sellers
    #   list variants on one page, and each row names its own.
    #
    # So the answer is the product's seller if it has one, else the variant's
    # own — a plain read, not an inheritance chain. Line items snapshot it at
    # add-to-cart, and the buy box and SKU check read it. Nil is first-party.
    #
    # @return [Spree::Seller, nil]
    def resolved_seller
      product&.seller || seller
    end

    # @return [Integer, nil]
    def resolved_seller_id
      product&.seller_id || self[:seller_id]
    end

    # Whether this variant sits on an owned product — the mode in which the
    # variant's own seller and delivery-profile columns carry no meaning.
    #
    # @return [Boolean]
    def owned_by_product_seller?
      product&.seller_id.present?
    end

    # Whether this row is a seller's offer on a master product — the only
    # shape that goes through review. A first-party row and a row on a
    # seller's own product are both covered by their product's review
    # (docs/plans/6.0-seller-master-catalog-listings.md).
    #
    # @return [Boolean]
    def offer?
      !owned_by_product_seller? && self[:seller_id].present?
    end

    # The live row in this offer's review trail, or nil.
    #
    # @return [Spree::ProductSubmission, nil]
    def latest_submission
      # Reads the loaded association when a caller preloaded it — otherwise
      # `latest_first.first` issues its own query per record, which is one
      # query per row on any list that expands the review.
      return submissions.max_by { |submission| [submission.created_at, submission.id] } if submissions.loaded?

      submissions.latest_first.first
    end

    # Why the marketplace turned this offer down, for the seller to read.
    # Nil once the offer moves on, so a stale note never shows against a row
    # that is no longer rejected.
    #
    # @return [String, nil]
    def rejection_reason
      return unless rejected?

      latest_submission&.review_note
    end

    # How this variant ships, on the same two-mode rule as the seller, keyed
    # on OWNERSHIP rather than on whether the product has a profile — every
    # product does, so "product's profile if set" would never reach the
    # variant's own and no seller on a master could ship differently.
    #
    # * Owned product: every variant ships as the product does; the variant's
    #   own column is meaningless and is kept blank.
    # * Master product: each seller's row names how that seller ships, and
    #   falls back to the master's profile when it does not.
    #
    # A plain read, not memoized.
    #
    # @return [Spree::DeliveryProfile, nil]
    def resolved_delivery_profile
      return product&.resolved_delivery_profile if owned_by_product_seller?

      delivery_profile || product&.resolved_delivery_profile
    end

    # @return [Integer, nil]
    def resolved_delivery_profile_id
      resolved_delivery_profile&.id
    end


    # Returns the options text of the variant.
    # @return [String] the options text of the variant
    def options_text
      @options_text ||= if read_association_in_memory?(:option_values)
                          option_values.sort_by do |ov|
                            ov.option_type.position
                          end.map { |ov| "#{ov.option_type.label}: #{ov.label}" }.to_sentence(words_connector: ', ', two_words_connector: ', ')
                        else
                          option_values.includes(:option_type).joins(:option_type).order("#{Spree::OptionType.table_name}.position").map do |ov|
                            "#{ov.option_type.label}: #{ov.label}"
                          end.to_sentence(words_connector: ', ', two_words_connector: ', ')
                        end
    end

    # Returns the exchange name of the variant.
    # @return [String] the exchange name of the variant
    def exchange_name
      option_values.any? ? options_text : name
    end

    # Returns the descriptive name of the variant.
    # @return [String] the descriptive name of the variant
    def descriptive_name
      option_values.any? ? "#{name} - #{options_text}" : name
    end

    # Plain-language contents description for a customs declaration. Customs
    # authorities reject marketing names, so merchants set an explicit one;
    # the product name is the fallback that keeps a declaration valid.
    # @return [String, nil]
    def customs_description_for_declaration
      customs_description.presence || name
    end

    # Returns the variant's media gallery.
    # Prefers product-level media linked via variant_media (5.5+) — these reuse
    # a single blob across variants. Falls back to direct variant images for
    # legacy uploads.
    # @return [ActiveRecord::Relation]
    def gallery_media
      return associated_media if has_associated_media?

      images
    end

    # Returns true if the variant has media (linked product-level or direct images).
    # Uses loaded associations when available, otherwise falls back to counter cache.
    # @return [Boolean]
    def has_media?
      return true if has_associated_media?
      return images.any? if images.loaded?

      media_count.positive?
    end

    alias has_images? has_media?

    # @return [Boolean] true if any product-level media is linked to this variant
    def has_associated_media?
      return variant_media.any? if variant_media.loaded?

      variant_media.exists?
    end

    # Updates primary_media_id to the first media item by position.
    # Called when media is added, removed, or reordered.
    # Uses gallery_media so product-level assets linked via VariantMedia are
    # considered alongside legacy variant-pinned images.
    def update_thumbnail!
      # Read through a fresh scope, never the cached association — this runs
      # from a media row's after_commit, and a loaded `images`/`associated_media`
      # would be missing the sibling rows created after it.
      candidates = gallery_media.reload.to_a
      # See Product#update_thumbnail! — a video without a still can't be a thumbnail.
      first_media = candidates.find(&:renderable_as_image?)

      update_column(:primary_media_id, first_media&.id)
    end

    # @deprecated Read #gallery_media directly; removed in 6.3. Nothing in
    #   Spree calls this — a hover image is a storefront presentation choice,
    #   not something core should name.
    # @return [Spree::Media, nil]
    def secondary_image
      Spree::Deprecation.warn('Spree::Variant#secondary_image is deprecated and will be removed in Spree 6.3. Use #gallery_media instead.')
      gallery_media.second
    end

    # @deprecated Read #gallery_media directly; removed in 6.3. Nothing in
    #   Spree calls this, and which images to show beside the main one is a
    #   storefront presentation choice.
    # @return [Array<Spree::Media>]
    def additional_images
      Spree::Deprecation.warn('Spree::Variant#additional_images is deprecated and will be removed in Spree 6.3. Use #gallery_media instead.')
      gallery_media.reject { |media| media.id == primary_media&.id }
    end

    # Returns an array of hashes with the option type name, value and label.
    #
    # The +presentation+ key keeps its name through the 6.0 column rename: it
    # is a return shape host apps read, nothing in Spree consumes it, and a
    # renamed hash key breaks silently.
    #
    # @return [Array<Hash>]
    def options
      @options ||= option_values.
                   includes(option_type: :product_option_types).
                   merge(product.product_option_types).
                   reorder('spree_product_option_types.position').
                   map do |option_value|
                     {
                       name: option_value.option_type.name,
                       value: option_value.name,
                       presentation: option_value.label
                     }
                   end
    end

    # Sets the option values for the variant
    # @param options [Array<Hash>] the options to set
    # @return [void]
    def options=(options = {})
      if product.nil?
        @pending_options = options
        return
      end

      options.each do |option|
        next if option[:name].blank? || option[:value].blank?

        set_option_value(option[:name], option[:value], option[:position])
      end
    end

    # Sets the option value for the given option name.
    # @param opt_name [String] the option name to set the option value for
    # @param opt_value [String] the option value to set
    # @param opt_type_position [Integer] the position of the option type
    # @return [void]
    def set_option_value(opt_name, opt_value, opt_type_position = nil)
      # The product's own store: option types are store-owned, and matching one
      # by name elsewhere would attach and extend another store's type.
      option_type = Spree::OptionType.for_store(product.store).where(name: opt_name.parameterize).first_or_initialize do |o|
        o.name = o.label = opt_name
        o.store = product.store
        o.save!
      end

      current_value = find_option_value(opt_name)

      if current_value.nil?
        # then we have to check to make sure that the product has the option type
        product_option_type = if (existing_prod_ot = product.product_option_types.find { |ot| ot.option_type_id == option_type.id })
                                existing_prod_ot
                              else
                                product_option_type = product.product_option_types.new
                                product_option_type.option_type = option_type
                              end
        product_option_type.position = opt_type_position if opt_type_position
        product_option_type.save! if product_option_type.new_record? || product_option_type.changed?
      else
        return if current_value.name.parameterize == opt_value.parameterize

        option_values.delete(current_value)
      end

      option_value = option_type.option_values.where(name: opt_value.parameterize).first_or_initialize do |o|
        o.name = o.label = opt_value
        o.save!
      end

      option_values << option_value
      save
    end

    # Returns the option value for the given option name.
    # @param opt_name [String] the option name to get the option value for
    # @return [Spree::OptionValue] the option value for the given option name
    def find_option_value(opt_name)
      option_values.includes(:option_type).detect { |o| o.option_type.name.parameterize == opt_name.parameterize }
    end

    # Returns the presentation of the option value for the given option type.
    # @param option_type [Spree::OptionType] the option type to get the option value for
    # @return [String] the presentation of the option value for the given option type
    def option_value(option_type)
      if option_type.is_a?(Spree::OptionType)
        option_values.detect { |o| o.option_type_id == option_type.id }.try(:label)
      else
        find_option_value(option_type).try(:label)
      end
    end

    # Returns the base price (global price, not from a price list) for the given currency.
    # Use price_for(context) when you need to resolve prices including price lists.
    # @param currency [String] the currency to get the price for
    # @return [Spree::Price] the base price for the given currency
    def price_in(currency)
      currency = currency&.upcase

      price = if read_association_in_memory?(:prices)
                prices.detect { |p| p.currency == currency && p.price_list_id.nil? }
              else
                prices.base_prices.find_by(currency: currency)
              end

      if price.nil?
        return Spree::Price.new(
          currency: currency,
          variant_id: id
        )
      end

      price
    rescue TypeError
      Spree::Price.new(
        currency: currency,
        variant_id: id
      )
    end

    # Returns the amount for the given currency.
    # @param currency [String] the currency to get the amount for
    # @return [BigDecimal] the amount for the given currency
    def amount_in(currency)
      price_in(currency).try(:amount)
    end

    # Returns the compare at amount for the given currency.
    # @param currency [String] the currency to get the compare at amount for
    # @return [BigDecimal] the compare at amount for the given currency
    def compare_at_amount_in(currency)
      price_in(currency).try(:compare_at_amount)
    end

    # Syncs base prices from an array of hashes.
    # Upserts prices for listed currencies, removes base prices for unlisted currencies.
    # On new records, builds prices in memory (saved when variant is saved).
    # On persisted records, saves prices immediately and removes unlisted currencies.
    # An empty array clears every base price — distinguished from `nil` (no
    # change requested), which falls through to the default ActiveRecord setter.
    # @param prices_params [Array<Hash>, nil] array of { currency:, amount:, compare_at_amount: }
    # @return [void]
    def prices=(prices_params)
      return super if prices_params.nil? || prices_params.first.is_a?(Spree::Price)

      currencies_in_payload = []

      prices_params.each do |price_data|
        price_data = price_data.to_h.with_indifferent_access
        currencies_in_payload << price_data[:currency]
        set_price(price_data[:currency], price_data[:amount], price_data[:compare_at_amount])
      end

      # Remove base prices for currencies not in the payload (including the
      # `prices_params == []` case, which clears every base price).
      prices.base_prices.where.not(currency: currencies_in_payload).destroy_all if persisted?
    end

    # Syncs stock items from an array of hashes.
    # Upserts stock for listed locations, soft-deletes stock items for unlisted locations.
    # On new records, defers to after_create callback.
    # @param stock_levels_params [Array<Hash>] array of { stock_location_id:, count_on_hand:, backorderable: }
    # @return [void]
    def stock_levels=(stock_levels_params)
      return super if stock_levels_params.blank? || stock_levels_params.first.is_a?(Spree::StockLevel)
      return if defer_stock_levels(:stock_levels=, stock_levels_params)

      location_ids_in_payload = []

      stock_levels_params.each do |stock_data|
        stock_data = stock_data.to_h.with_indifferent_access
        location = stock_location_for_param(stock_data[:stock_location_id])
        # A stale or foreign location id is skipped rather than raising, which
        # is what #stock_levels_attributes= already does for the same payload.
        next if location.nil?

        location_ids_in_payload << location.id
        set_stock(stock_data[:count_on_hand], stock_data[:backorderable], location)
      end

      # Soft-delete stock levels for locations not in the payload
      stock_levels.where.not(stock_location_id: location_ids_in_payload).destroy_all if persisted?
    end

    # @deprecated Use {#stock_levels}; removed in 6.3.
    def stock_items
      Spree::Deprecation.warn('Spree::Variant#stock_items is deprecated and will be removed in Spree 6.3. Use #stock_levels instead.')
      stock_levels
    end

    # @deprecated Use {#stock_levels=}; removed in 6.3.
    def stock_items=(value)
      Spree::Deprecation.warn('Spree::Variant#stock_items= is deprecated and will be removed in Spree 6.3. Use #stock_levels= instead.')
      self.stock_levels = value
    end

    # The v3 API sends `stock_levels: [...]`, which the params normalizer
    # rewrites to nested attributes — and Rails would then write count_on_hand
    # straight onto the row. Each entry is routed through {#set_stock} instead,
    # so a count typed in the dashboard lands in the stock history like every
    # other change. Entries are upserted and never removed, which is what
    # accepts_nested_attributes_for did here.
    #
    # @param rows [Array<Hash>, Hash]
    # @return [void]
    def stock_levels_attributes=(rows)
      rows = rows.values if rows.respond_to?(:values) && !rows.is_a?(Array)
      return if defer_stock_levels(:stock_levels_attributes=, rows)

      Array.wrap(rows).each do |row|
        row = (row.respond_to?(:to_unsafe_h) ? row.to_unsafe_h : row.to_h).with_indifferent_access
        next if row[:stock_location_id].blank? || row[:count_on_hand].blank?

        stock_location = stock_location_for_param(row[:stock_location_id])
        next if stock_location.nil?

        set_stock(row[:count_on_hand], row[:backorderable], stock_location)
      end
    end

    # @deprecated Use +stock_levels_attributes=+; removed in 6.3.
    def stock_items_attributes=(value)
      Spree::Deprecation.warn(
        'Spree::Variant#stock_items_attributes= is deprecated and will be removed in Spree 6.3. Use #stock_levels_attributes= instead.'
      )
      self.stock_levels_attributes = value
    end

    # Sets the base price (global price, not for a price list) for the given currency.
    # @param currency [String] the currency to set the price for
    # @param amount [BigDecimal] the amount to set
    # @param compare_at_amount [BigDecimal] the compare at amount to set
    # @return [void]
    def set_price(currency, amount, compare_at_amount = nil)
      # When the prices association is already loaded (eager-loaded for
      # serialization), reuse the cached base-price instance so readers that
      # branch on `prices.loaded?` (the Internal provider's resolution,
      # #price_in, serializers)
      # observe the write without a reload. `base_prices.find_or_initialize_by`
      # would issue a fresh query and return a detached object, leaving the
      # loaded collection — and the serialized response — stale.
      existing =
        if prices.loaded?
          prices.detect { |p| p.price_list_id.nil? && p.currency == currency }
        else
          prices.base_prices.find_by(currency: currency)
        end

      # A blank amount means the merchant left that currency empty, which is
      # the same statement as leaving it out of the payload: there is no base
      # price in this currency. Writing it would persist a nil amount, and a
      # base price (unlike a price-list placeholder) must have one.
      if amount.blank?
        return if existing.nil?

        prices.delete(existing) if prices.loaded?
        existing.destroy if existing.persisted?
        return
      end

      price = existing || if prices.loaded?
                            prices.build(currency: currency)
                          else
                            prices.base_prices.build(currency: currency)
                          end

      price.amount = amount
      price.compare_at_amount = compare_at_amount
      price.save! if persisted?
    end

    # Returns the price for the given context or options.
    #
    # Answered by the store's pricing provider, which is Spree's own resolver
    # unless a connector has been configured. An external provider's price is
    # an unsaved, readonly Spree::Price — see Spree::PricingProvider::Base.
    #
    # @param context_or_options [Spree::Pricing::Context|Hash] the context or options to get the price for
    # @return [Spree::Price, nil] the price for the given context or options
    def price_for(context_or_options)
      context = if context_or_options.is_a?(Spree::Pricing::Context)
                  context_or_options
                elsif context_or_options.is_a?(Hash)
                  Spree::Pricing::Context.new(**context_or_options.merge(variant: self))
                else
                  raise ArgumentError, 'Must provide a Pricing::Context or options hash'
                end

      Spree::Pricing::PriceResolution.call(context)
    end

    # Sets the count at a location. The correction goes through an `adjusted`
    # movement so it shows up in the stock history like every other change.
    # A count below zero is refused whatever the variant's backorder settings
    # say, so a caller passing one gets ActiveRecord::RecordInvalid.
    #
    # @param count_on_hand [Integer] the count the level should end up at
    # @param backorderable [Boolean, nil] left as it is when nil
    # @param stock_location [Spree::StockLocation, nil] defaults to the store's
    # @return [void]
    def set_stock(count_on_hand, backorderable = nil, stock_location = nil)
      stock_location ||= default_stock_location
      stock_level = if stock_levels.loaded?
                      stock_levels.detect { |level| level.stock_location_id == stock_location.id } ||
                        stock_levels.build(stock_location: stock_location)
                    else
                      stock_levels.find_or_initialize_by(stock_location: stock_location)
                    end
      # `unless nil?`, not `if present?` — a caller passing false means it.
      stock_level.backorderable = backorderable unless backorderable.nil?

      # Nothing is saved yet, so the count rides on the in-memory record and
      # the autosave association persists it with the variant.
      unless persisted?
        stock_level.count_on_hand = count_on_hand
        return
      end

      stock_level.save! if stock_level.changed?

      delta = count_on_hand.to_i - stock_level.count_on_hand.to_i
      return if delta.zero?

      # Through the level already in hand rather than StockLocation#adjust,
      # which would look the same row up again.
      stock_level.stock_movements.create!(quantity: delta, kind: 'adjusted',
                                          reason: Spree::StockMovement.default_adjustment_reason)
    end

    def default_stock_location
      Spree::Store.current.default_stock_location
    end

    def price_modifier_amount_in(currency, options = {})
      return 0 unless options.present?

      options.keys.map do |key|
        m = "#{key}_price_modifier_amount_in".to_sym
        if respond_to? m
          send(m, currency, options[key])
        else
          0
        end
      end.sum
    end

    # Returns the price modifier amount of the variant.
    # @param options [Hash] the options to get the price modifier amount for
    # @return [BigDecimal] the price modifier amount of the variant
    def price_modifier_amount(options = {})
      return 0 unless options.present?

      options.keys.map do |key|
        m = "#{key}_price_modifier_amount".to_sym
        if respond_to? m
          send(m, options[key])
        else
          0
        end
      end.sum
    end

    # Returns the compare at price of the variant.
    # @return [BigDecimal] the compare at price of the variant
    def compare_at_price
      @compare_at_price ||= price_in(cost_currency).try(:compare_at_amount)
    end

    # Returns true if the variant is in stock.
    # @return [Boolean] true if the variant is in stock
    def in_stock?
      @in_stock ||= total_on_hand.positive?
    end

    # Returns true if the variant is backorderable.
    # @return [Boolean] true if the variant is backorderable
    def backorderable?
      @backorderable ||= quantifier.backorderable?
    end

    def on_sale?(currency)
      @on_sale ||= price_in(currency)&.discounted?
    end

    delegate :total_on_hand, :available_stock, :reserved_quantity, :can_supply?, to: :quantifier

    alias is_backorderable? backorderable?

    # Whether a shopper could buy this right now.
    #
    # Availability first, then stock: a row that is not on sale — an offer in
    # review, one the marketplace sent back, a discontinued variant — is not
    # purchasable however full its shelf is. Stock alone answered this before
    # variants had a status, and every caller (the cart, the buy box, the
    # product rollups, the exchange workflow) already meant the narrower
    # question (docs/plans/6.0-seller-master-catalog-listings.md, Decision 3).
    #
    # A pre-order is the exception: it is sold before the product's publication
    # date by design, and `preorder?` applies the same status test.
    #
    # @return [Boolean]
    def purchasable?
      (available? || preorder?) && (in_stock? || oversellable_now?)
    end

    # Whether a shopper could put this in a cart in the currency. Stock alone
    # is not enough: the cart refuses a variant unless it has a base price
    # there or a price list or pricing provider quoted one for the shopper.
    #
    # @param currency [String]
    # @param quote [Spree::Price, nil] the price resolved for the shopper, when known
    # @return [Boolean]
    def purchasable_in?(currency, quote: nil)
      purchasable? && (quote&.amount.present? || amount_in(currency).present?)
    end

    # Whether the variant can currently be bought by overselling — via
    # backorder or pre-order. Unlimited when +backorder_limit+ is nil (empty =
    # no cap); with a limit, purchasable only while the oversell allowance
    # remains.
    #
    # @return [Boolean]
    def oversellable_now?
      return false unless backorderable? || preorder?

      backorder_limit.nil? || can_supply?(1)
    end

    # Shortcut method to determine if inventory tracking is enabled for this variant
    # This considers both the variant tracking flag and the store's setting
    def should_track_inventory?
      track_inventory? && store_preference(:track_inventory_levels)
    end

    # Variants carry no store of their own; the product owns it.
    # @return [Spree::Store, nil]
    def preference_store
      # The request's store instance when it is this one, so a page of
      # variants reads its settings from one record rather than a copy each.
      current_store = Spree::Current.store
      return current_store if current_store && product&.store_id == current_store.id

      product&.store
    end

    # The cubic meters one unit of this variant occupies. Multiplying the
    # raw dimension columns would answer in whatever unit the merchant typed,
    # which is a sixteenfold error between inches and centimeters — so the
    # name means CBM everywhere it appears (Variant, ContentItem, Package).
    #
    # @return [BigDecimal]
    def volume
      Spree::Measurement.cubic_meters(width, height, depth, unit: dimensions_unit) || 0
    end

    def dimension
      (width || 0) + (height || 0) + (depth || 0)
    end

    # Returns the weight unit for the variant
    # @return [String]
    # Falls back to the variant's own store, like {#dimensions_unit} below —
    # on a multi-store install the default store's unit is someone else's,
    # and converting a kilogram catalog as pounds misweighs every quote.
    def weight_unit
      attributes['weight_unit'] || (preference_store || Spree::Store.default)&.preferred_weight_unit
    end

    # The unit this variant's width/height/depth are expressed in. Falls back
    # to what the store's unit system implies, which is what every other
    # dimension in the store already means — there is no separate store
    # preference for it, so a second settable value cannot contradict the
    # first. Mirrors {#weight_unit}, which has always resolved this way.
    #
    # Surfaces that show or export what the merchant actually stored — the CSV
    # export, so a round-trip does not stamp one store's unit onto every
    # variant — read the raw column instead.
    #
    # @return [String] one of {DIMENSION_UNITS}
    def dimensions_unit
      attributes['dimensions_unit'].presence || self.class.store_dimensions_unit(preference_store)
    end

    # @param store [Spree::Store, nil]
    # @return [String]
    def self.store_dimensions_unit(store)
      store ||= Spree::Store.default
      store&.metric_unit_system? ? 'cm' : 'in'
    end

    def discontinue!
      update_attribute(:discontinue_on, Time.current)
    end

    def discontinued?
      !!discontinue_on && discontinue_on <= Time.current
    end

    def backordered?
      @backordered ||= !in_stock? && stock_levels.exists?(backorderable: true)
    end

    # Is this variant purely digital? (no physical product)
    #
    # Answered by the variant's own profile so a download and its printed
    # edition can sit on one product — the profile kind declares it, here as
    # everywhere else.
    #
    # @return [Boolean]
    def digital?
      !!resolved_delivery_profile&.digital?
    end

    def with_digital_assets?
      digital_assets.any?
    end

    # The variant's own purchasing rules — the base every cart obeys, and the
    # floor a buyer falls back to when their catalogs state nothing. A buyer's
    # effective rules resolve through {Spree::Catalogs::ResolveQuantityRules};
    # nothing below the cart layer reads either.
    #
    # @return [Spree::QuantityRule]
    def quantity_rule
      Spree::QuantityRule.new(
        minimum_order_quantity: minimum_order_quantity,
        order_multiple: order_multiple
      )
    end

    # True when this variant is quoted in cartons rather than units. Requires
    # +units_per_carton+, which the validation above guarantees.
    #
    # @return [Boolean]
    def sold_by_carton?
      purchase_unit == 'carton' && units_per_carton.to_i.positive?
    end

    # How many cartons a unit quantity fills, rounded up — a part carton still
    # ships as a carton. Nil when the variant declares no carton size.
    #
    # @param quantity [Integer]
    # @return [Integer, nil]
    def cartons_for(quantity)
      return nil unless units_per_carton.to_i.positive?

      (quantity.to_i / units_per_carton.to_f).ceil
    end

    # The cubic meters one packed carton of this variant occupies. Geometry
    # comes from the shared carton row, so correcting a carton size fixes
    # every product packed in it.
    #
    # @return [BigDecimal, nil]
    def carton_volume
      carton_package_type&.volume
    end

    # How many units a full pallet of this variant holds. Nil unless both
    # halves of the chain are recorded.
    #
    # @return [Integer, nil]
    def units_per_pallet
      return if units_per_carton.to_i.zero? || cartons_per_pallet.to_i.zero?

      units_per_carton * cartons_per_pallet
    end

    private

    def order_multiple_fits_cartons
      return if order_multiple.to_i.zero? || units_per_carton.to_i.zero?
      return if (order_multiple % units_per_carton).zero? || (units_per_carton % order_multiple).zero?

      errors.add(:order_multiple, :incompatible_with_carton, units_per_carton: units_per_carton)
    end

    # A pallet or a shipping box is not what a product is packed into; only
    # a carton row can stand in this slot.
    def carton_package_type_is_a_carton
      return if carton_package_type.blank? || carton_package_type.carton?

      errors.add(:carton_package_type, :must_be_a_carton)
    end

    def carton_purchase_unit_has_divisor
      return unless purchase_unit == 'carton'
      return if units_per_carton.to_i.positive?

      errors.add(:units_per_carton, :required_for_carton_purchase_unit)
    end

    # Resolved through the product's own store, because
    # +Spree::StockLocation.find_by_param+ is global: an id belonging to another
    # store would otherwise resolve and put this variant's stock in that store's
    # warehouse. There is no global fallback — a variant is only reachable
    # through a product, and a product belongs to a store.
    #
    # @param param [String, Integer, nil] prefixed or raw stock location id
    # @return [Spree::StockLocation, nil]
    def stock_location_for_param(param)
      return if param.blank?

      product&.store&.stock_locations&.find_by_param(param)
    end

    # +product.variants.create(stock_levels_attributes: …)+ assigns attributes
    # before Rails wires the owner, so the store these location ids have to be
    # scoped against is not known yet. The payload waits for the product rather
    # than resolving against every warehouse in the installation.
    #
    # @return [Boolean] true when the write was deferred
    def defer_stock_levels(writer, payload)
      return false if product.present?

      @pending_stock_levels = { writer: writer, payload: payload }
      true
    end

    def pending_stock_levels?
      @pending_stock_levels.present?
    end

    def apply_pending_stock_levels
      pending = @pending_stock_levels
      @pending_stock_levels = nil

      public_send(pending[:writer], pending[:payload])
    end

    def pending_options?
      @pending_options.present?
    end

    def apply_pending_options
      return unless @pending_options

      options_to_apply = @pending_options
      @pending_options = nil

      options_to_apply.each do |option|
        next if option[:name].blank? || option[:value].blank?

        set_option_value(option[:name], option[:value], option[:position])
      end
    end

    def ensure_not_in_complete_orders
      if orders.complete.any?
        errors.add(:base, :cannot_destroy_if_attached_to_line_items)
        throw(:abort)
      end
    end

    def remove_line_items_from_incomplete_orders
      Spree::Variants::RemoveFromIncompleteOrdersJob.perform_later(self)
    end

    def quantifier
      Spree::Stock::Quantifier.new(self)
    end

    def set_cost_currency
      self.cost_currency = (product&.store || Spree::Store.default).default_currency if cost_currency.blank?
    end

    # Only the product's own store's locations — a new variant must not grow
    # stock items in every other store's warehouses — and of those, a seller's
    # location only stocks what that seller sells.
    def create_stock_levels
      locations = product&.store ? product.store.stock_locations : StockLocation.all
      locations.where(propagate_all_variants: true, seller_id: [nil, resolved_seller_id].uniq).each do |stock_location|
        stock_location.propagate_variant(self)
      end
    end

    def disable_sku_validation?
      store_preference(:disable_sku_validation)
    end

    # A SKU identifies an item within one seller's catalog, not across the
    # marketplace: two sellers listing the same manufacturer part number is
    # ordinary, and rejecting the second one would be refusing the sale.
    #
    # Compared on the *resolved* seller, so a seller who owns whole products
    # is separated from another who does, not merged into the nil scope.
    #
    # Case-insensitive over a join, so it runs behind index_spree_variants_on_sku
    # rather than on it. A functional index on LOWER(sku) would suit it better,
    # but MariaDB rejects MySQL's syntax for one, so bulk writers that care pay
    # this or turn the check off with the disable_sku_validation preference.
    # Reads the raw column, not the resolved seller: what is being checked is
    # the variant's *own* link, and a product-owned variant has none to check.
    def blank_owned_product_overrides
      return unless owned_by_product_seller?

      self.seller_id = nil
      self.delivery_profile_id = nil
    end

    def seller_must_belong_to_store
      return if self[:seller_id].nil?

      store = product&.store
      return if store.nil?
      return if association(:seller).reader&.store_id == store.id

      errors.add(:seller, :invalid)
    end

    def delivery_profile_must_belong_to_store
      return if self[:delivery_profile_id].nil?

      store = product&.store
      return if store.nil?
      return if association(:delivery_profile).reader&.store_id == store.id

      errors.add(:delivery_profile, :invalid)
    end

    # Same guard as the delivery profile above, widened to ownership: a carton
    # must belong to this store, and be either the marketplace's shared
    # vocabulary or this variant's own seller's. Another seller's carton must
    # never be reachable by id — its measurements would feed this variant's
    # freight rollups (docs/plans/6.0-seller-package-types.md).
    def carton_package_type_must_belong_to_store
      return if self[:carton_package_type_id].nil?

      store = product&.store
      return if store.nil?

      carton = association(:carton_package_type).reader
      return if carton&.store_id == store.id && carton.available_to_seller?(resolved_seller_id)

      errors.add(:carton_package_type, :invalid)
    end

    def validate_sku_uniqueness
      scope = self.class.for_seller(resolved_seller_id).
              where(deleted_at: nil).
              where(self.class.arel_table[:sku].lower.eq(sku.to_s.downcase))
      # Honour a host app's tenancy scope, as the validator this replaced did.
      # Empty in core, so this narrows nothing here.
      Array(self.class.spree_base_uniqueness_scope).each do |attribute|
        scope = scope.where(attribute => self[attribute])
      end
      scope = scope.where.not(id: id) if persisted?

      errors.add(:sku, :taken, value: sku) if scope.exists?
    end

    def clear_line_items_cache
      line_items.update_all(updated_at: Time.current)
    end

    def create_default_stock_level
      return if stock_levels.any?

      Spree::Store.current.default_stock_location.set_up_stock_level(self)
    end

    # Turning tracking off writes the remaining stock away. That is a stock
    # decision, so it goes in the log like any other correction rather than
    # disappearing through update_all.
    def handle_track_inventory_change
      return unless track_inventory_previously_changed?
      return if track_inventory

      stock_levels.reload.each do |stock_level|
        next if stock_level.count_on_hand.zero?

        stock_level.stock_location.adjust(
          self, -stock_level.count_on_hand, reason: Spree::StockMovement.default_adjustment_reason
        )
      end
    end

    def increment_product_variant_count
      Spree::Product.increment_counter(:variant_count, product_id)
    end

    def decrement_product_variant_count
      Spree::Product.decrement_counter(:variant_count, product_id)
    end

    def adjust_product_variant_count
      was_active, now_active = saved_change_to_status.map { |status| status == 'active' }
      return if was_active == now_active

      now_active ? increment_product_variant_count : decrement_product_variant_count
    end
  end
end
