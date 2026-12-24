# PRODUCTS
# Products represent an entity for sale in a store.
# Products can have variations, called variants
# Products properties include description, permalink, availability,
#   shipping category, etc. that do not change by variant.
#
# VARIANTS
# Every product has at least one variant. Simple products have a single variant
# with no option values; products with options have one variant per combination.
# `default_variant` is the "face" of the product — price, SKU, size, weight, etc.
# are delegated to it. Inventory units are tied to Variant; the sum of each
# variant's on_hand determines the product's "on_hand" level.
#

module Spree
  class Product < Spree.base_class
    include Spree::CSV::CustomFieldsHelper

    has_prefix_id :prod # Stripe: prod_

    acts_as_paranoid
    acts_as_taggable_on :tags, :labels
    acts_as_taggable_tenant :store_id
    normalizes :name, with: ->(value) { value&.to_s&.squish&.presence }

    include Spree::ProductScopes
    include Spree::TranslatableResource
    include Spree::MemoizedData
    include Spree::SanitizableRichText
    include Spree::HasCustomFields
    include Spree::CustomFieldFilterable
    include Spree::Metadata
    include Spree::HasExternalReferences
    include Spree::Searchable
    include Spree::Product::Slugs
    include Spree::Product::Channels
    include Spree::Product::MarketAvailability
    include Spree::SearchIndexable
    include Spree::StorePreferences
    include Spree::StoreOwnedTaxCategory

    publishes_lifecycle_events
    publishes_events :activated, :approved, :archived, :back_in_stock, :drafted, :out_of_stock, :proposed, :rejected

    MEMOIZED_METHODS = %w[total_on_hand default_variant_id tax_category default_variant variant_for_images
                          primary_category buy_box_variants resolved_delivery_profile
                          purchasable? in_stock? backorderable? digital?]

    # Statuses an operator sets directly. `bulk_status_update` validates
    # against this, which is why the review statuses are not in it: reaching
    # `proposed` is a seller submitting and reaching `rejected` is an operator
    # deciding, and neither is a value to assign in bulk.
    STATUSES = %w[draft active archived].freeze

    # Where a product sits in the marketplace review lifecycle. Only the
    # workflows (Products::Propose, ::Approve, ::Reject) move a product in or
    # out of these; see docs/plans/6.0-seller-product-submission.md.
    REVIEW_STATUSES = %w[proposed rejected].freeze

    ALL_STATUSES = (STATUSES + REVIEW_STATUSES).freeze

    # What a change to each column tells collection rules (Spree::CollectionRule.reads).
    COLLECTION_FACTS_BY_COLUMN = { 'available_on' => :available_on, 'name' => :name, 'product_type_id' => :product_type,
                                   'seller_id' => :seller }.freeze

    TRANSLATABLE_FIELDS = %i[name description slug meta_description meta_title].freeze
    RICH_TEXT_TRANSLATABLE_FIELDS = %i[description].freeze
    translates(*TRANSLATABLE_FIELDS, column_fallback: Spree.mobility_column_fallback)

    has_spree_rich_text :description

    # Translated descriptions live on the Mobility translation table, so writes
    # through locale accessors or +upsert_translations+ never touch the base
    # record's +description+ attribute — the translation model needs its own
    # sanitization pass.
    self::Translation.class_eval do
      include Spree::SanitizableRichText

      normalizes :name, :meta_title, with: ->(value) { value&.to_s&.squish&.presence }
      sanitizes_rich_text :description
    end

    # we need to have this callback before any dependent: :destroy associations
    # https://github.com/rails/rails/issues/3458
    before_destroy :ensure_not_in_complete_orders
    before_destroy :remember_price_lists
    after_destroy :announce_price_list_departures

    has_many :product_option_types, -> { order(:position) }, dependent: :destroy, inverse_of: :product
    has_many :option_types, through: :product_option_types
    has_many :product_categories, -> { order(created_at: :asc) }, class_name: 'Spree::ProductCategory',
                                                                  dependent: :destroy, inverse_of: :product
    has_many :categories, through: :product_categories, class_name: 'Spree::Category', source: :category,
                          dependent: :destroy
    # The categories the current channel shows. Store API filters on a
    # product's categories (`q[categories_name_cont]`) read these, so a
    # category the channel hides cannot be probed through a filter.
    has_many :storefront_categories, -> { where(id: Spree::Category.published_on(Spree::Current.channel).select(:id)) },
             through: :product_categories, class_name: 'Spree::Category', source: :category
    has_many :taxonomies, through: :categories, deprecated: true

    # @deprecated The classification_count column was renamed to categories_count in 6.0.
    alias_attribute :classification_count, :categories_count

    # @deprecated Use #product_categories; removed in 6.3.
    # The live row in the review trail, or nil for a product nobody submitted.
    #
    # @return [Spree::ProductSubmission, nil]
    def latest_submission
      submissions.latest_first.first
    end

    # Why the marketplace turned this listing down, for the seller to read.
    # Answers nil once the product moves on, so a stale note never shows
    # against a product that is no longer rejected.
    #
    # @return [String, nil]
    def rejection_reason
      return unless rejected?

      latest_submission&.review_note
    end

    # Whether this product is waiting on, or has had, a marketplace decision.
    #
    # @return [Boolean]
    def in_review?
      REVIEW_STATUSES.include?(status)
    end

    def classifications
      Spree::Deprecation.warn('Spree::Product#classifications is deprecated and will be removed in Spree 6.3. Use #product_categories instead.')
      product_categories
    end

    # @deprecated Use #categories / #category_ids; removed in 6.3.
    def taxons
      Spree::Deprecation.warn('Spree::Product#taxons is deprecated and will be removed in Spree 6.3. Use #categories instead.')
      categories
    end

    def taxons=(value)
      Spree::Deprecation.warn('Spree::Product#taxons= is deprecated and will be removed in Spree 6.3. Use #categories= instead.')
      self.categories = value
    end

    def taxon_ids
      Spree::Deprecation.warn('Spree::Product#taxon_ids is deprecated and will be removed in Spree 6.3. Use #category_ids instead.')
      category_ids
    end

    def taxon_ids=(ids)
      Spree::Deprecation.warn('Spree::Product#taxon_ids= is deprecated and will be removed in Spree 6.3. Use #category_ids= instead.')
      self.category_ids = ids
    end

    # Whether promotions may discount this product at all: the one place a
    # product opts out of every promotion. A gift card never takes a discount,
    # and the deprecated `promotionable` column is read until 6.6.
    def discountable?
      !gift_card? && promotionable?
    end

    # Whether selling this product is a supply tax applies to. A gift card is
    # a prepayment: the tax is due on what the card later buys.
    def taxable?
      !gift_card?
    end

    # Whether the price paid must be the base price exactly, as for a gift
    # card, whose price is the value it is issued with. Such a product is on
    # no price list, is priced by no external provider and takes no manual
    # discount.
    def sold_at_face_value?
      gift_card?
    end

    # Whether a gift card or store credit may pay for this product. Prepaid
    # money does not buy more prepaid money.
    def payable_with_balance?
      !gift_card?
    end

    # Whether only the store itself may sell this product, never a seller.
    def operator_only?
      gift_card?
    end

    # @deprecated Exclude products with a product or category promotion rule
    #   set to `none`. Kept until 6.6 with the Admin API field that writes it.
    def promotionable=(value)
      Spree::Deprecation.warn(
        'Spree::Product#promotionable= is deprecated and will be removed in Spree 6.6. ' \
        'Exclude products from a promotion with a product or category rule set to "none" instead.'
      )
      super
    end

    has_many :product_collections, class_name: 'Spree::ProductCollection', dependent: :destroy, inverse_of: :product, autosave: true
    has_many :collections, through: :product_collections, dependent: :destroy
    has_many :collection_exclusions, class_name: 'Spree::CollectionExclusion', dependent: :delete_all
    has_many :catalog_products, class_name: 'Spree::CatalogProduct', dependent: :destroy_async, inverse_of: :product
    has_many :subscription_plan_products, class_name: 'Spree::SubscriptionPlanProduct', dependent: :delete_all, inverse_of: :product
    has_many :subscription_plans, through: :subscription_plan_products, class_name: 'Spree::SubscriptionPlan'
    has_many :catalogs, through: :catalog_products

    # Dropped with the product so a deleted product stops excluding itself from
    # delivery methods. Destroyed inline rather than async — a product sits in
    # at most a handful of exclusion rules, and deferring it would leave the
    # rule reporting an id the API can no longer resolve.
    has_many :delivery_method_rule_products, class_name: 'Spree::DeliveryMethodRuleProduct',
             dependent: :destroy, inverse_of: :product

    has_many :product_promotion_rules, class_name: 'Spree::ProductPromotionRule'
    has_many :promotion_rules, through: :product_promotion_rules, class_name: 'Spree::PromotionRule'

    has_many :promotions, through: :promotion_rules, class_name: 'Spree::Promotion'

    has_many :possible_promotions, -> { advertised.active }, through: :promotion_rules,
                                                             class_name: 'Spree::Promotion',
                                                             source: :promotion

    belongs_to :tax_category, class_name: 'Spree::TaxCategory', optional: true
    belongs_to :product_type, class_name: 'Spree::ProductType', optional: true, counter_cache: :products_count
    # The seller this product belongs to on a marketplace. Nil is the
    # operator's own catalog — which is everything, on a store selling only
    # its own goods.
    belongs_to :seller, class_name: 'Spree::Seller', optional: true, inverse_of: :products

    # How this product ships: origins, zones and methods all hang off the
    # profile. Required — a product without one could not be fulfilled at
    # all — and auto-assigned on create (type template, else the store's
    # default profile), so callers never have to think about it. The FK is
    # the renamed 5.x shipping_category_id, so migrated catalogs arrive
    # already assigned.
    belongs_to :delivery_profile, class_name: 'Spree::DeliveryProfile', inverse_of: :products

    # Every one of the product's variants now resolves its profile through
    # +resolved_delivery_profile+, which memoizes — so a reassignment has to
    # drop the memo, or the whole fleet keeps shipping on the old profile
    # until the product is saved.
    %i[delivery_profile delivery_profile_id].each do |name|
      define_method(:"#{name}=") do |value|
        @resolved_delivery_profile = nil
        @digital = nil
        super(value)
      end
    end

    # Guards every write path (including raw prefixed-id assignment) against
    # linking another store's profile.
    validate :delivery_profile_must_belong_to_store, if: :delivery_profile_id_changed?
    validate :tax_category_must_belong_to_store, if: -> { tax_category_id_changed? || store_id_changed? }
    validate :variant_tax_categories_must_belong_to_store, if: -> { persisted? && store.present? && store_id_changed? }
    # Either side moving breaks the pair, and a product's store is not frozen
    # after create, so watching only the seller would let a move carry the old
    # store's seller along.
    validate :seller_must_belong_to_store, if: -> { seller_id_changed? || store_id_changed? }

    # Every product has at least one variant. `default_variant` is the "face" of
    # the product (price display, default add-to-cart, property delegation).
    has_many :variants,
             -> { order(:position) },
             inverse_of: :product,
             class_name: 'Spree::Variant',
             dependent: :destroy

    belongs_to :default_variant, class_name: 'Spree::Variant', optional: true, autosave: true

    has_many :prices, through: :variants

    has_many :stock_levels, through: :variants

    has_many :line_items, through: :variants
    has_many :orders, through: :line_items
    has_many :completed_orders, -> { reorder(nil).distinct.complete }, through: :line_items, source: :order

    has_many :media, -> { order(:position) }, as: :viewable, dependent: :destroy, class_name: 'Spree::Media'

    # The review trail for a seller's listing. Append-only: the latest row is
    # the live one (docs/plans/6.0-seller-product-submission.md).
    has_many :submissions, class_name: 'Spree::ProductSubmission', dependent: :destroy, inverse_of: :product

    has_many :variant_images, -> { order(:position) }, source: :images, through: :variants

    belongs_to :primary_media, class_name: 'Spree::Media', optional: true, foreign_key: :primary_media_id

    has_many :option_value_variants, class_name: 'Spree::OptionValueVariant', through: :variants
    has_many :option_values, class_name: 'Spree::OptionValue', through: :variants

    has_many :digital_assets, through: :variants, class_name: 'Spree::DigitalAsset'
    has_many :digitals, through: :variants, class_name: 'Spree::DigitalAsset', source: :digital_assets, deprecated: true

    after_initialize :assign_default_tax_category
    # Again once the store is known: a product built before its store was set
    # took the default of whichever store was current then.
    before_validation :reassign_default_tax_category, on: :create
    # The type's profile is a creation-time template: stamped here, never
    # synced afterwards — reassigning the type later leaves the product's
    # profile alone. Falls back to the store's default profile, keeping the
    # required association satisfiable without the caller naming one.
    before_validation :stamp_template_delivery_profile, on: :create
    before_validation :apply_gift_card_rules, if: :gift_card?

    after_create :sync_associations_from_product_type
    after_update :sync_associations_from_product_type, if: :saved_change_to_product_type_id?
    after_create :ensure_default_variant
    after_create :set_default_variant

    after_save :auto_promote_default_variant
    after_save :stop_tracking_gift_card_inventory, if: -> { gift_card? && saved_change_to_gift_card? }

    after_commit :auto_match_collections_after_save, on: %i[create update]
    after_commit :apply_collection_picks, if: -> { @picked_collection_ids }

    with_options length: { maximum: 255 }, allow_blank: true do
      validates :meta_keywords
      validates :meta_title
    end
    with_options presence: true do
      validates :name
    end

    # Every persisted product must keep a default variant. It's assigned on
    # create by +set_default_variant+, so only enforce it on update.
    validates :default_variant, presence: true, on: :update

    validate :discontinue_on_must_be_later_than_make_active_at, if: -> { make_active_at && discontinue_on }
    # A gift card is the marketplace's liability, not a seller's sale.
    validate :gift_card_must_belong_to_operator, if: :operator_only?
    # Every order line reads the flag live, so flipping it on a product that
    # has sold would issue cards for goods, or none for cards already bought.
    validate :gift_card_fixed_once_sold, if: -> { persisted? && gift_card_changed? }

    scope :for_store, ->(store) { where(store_id: store.id) }
    # Products belonging to the given seller. Passing nil selects the
    # operator's own catalog, which on a store with no sellers is everything.
    # The same answer `Seller#products` gives, as a scope a bulk read can chain.
    scope :for_seller, ->(seller) { where(seller_id: seller.respond_to?(:id) ? seller.id : seller) }
    scope :not_archived, -> { where.not(status: 'archived') }
    scope :on_sale, lambda { |currency = nil|
                      currency ||= Spree::Store.default.default_currency
                      with_currency(currency).
                        where.not(spree_prices: { amount: 0 }).
                        where.not(spree_prices: { compare_at_amount: [nil, 0] }).
                        where("#{Spree::Price.table_name}.compare_at_amount > #{Spree::Price.table_name}.amount")
                    }

    # @param store [Spree::Store] whose custom-field definitions take part in
    #   the search. Definitions are store-owned, so the caller says which store
    #   is searching; `Spree::Current.store` is the request's answer and a
    #   background caller (an export, say) passes its own.
    # @param audience [Symbol, nil] `:store` keeps a shopper's search off the
    #   custom fields hidden from the storefront; `nil` is the back office
    scope :search, ->(query, store = Spree::Current.store, audience: nil) {
      next none if query.blank?

      product_ids = Spree::Variant.search_by_product_name_or_sku(query).pluck(:product_id)

      searchable_definitions = store.custom_field_definitions.
                               for_resource_type('Spree::Product').
                               searchable
      searchable_definitions = searchable_definitions.storefront_visible if audience == :store

      # Only pay for the custom_field scan when some definition opts into search;
      # the leading-wildcard LIKE over spree_custom_fields can't use an index.
      custom_field_ids = if searchable_definitions.exists?
                        joins(custom_fields: :custom_field_definition).
                          merge(searchable_definitions).
                          where(search_condition(Spree::CustomField, :value, query)).
                          unscope(:order).distinct.pluck(:id)
                      else
                        []
                      end

      where(id: (product_ids + custom_field_ids).uniq.compact)
    }

    scope :archivable, -> { where(status: %w[active draft]) }
    scope :by_source, ->(source) { send(source) }
    scope :published, -> { where(status: 'active') }

    accepts_nested_attributes_for(
      :variants,
      allow_destroy: true,
      reject_if: lambda do |v|
        v[:option_value_variants_attributes].blank? && v[:stock_levels_attributes].blank? && v[:prices_attributes].blank?
      end
    )
    accepts_nested_attributes_for(
      :product_option_types,
      allow_destroy: true,
      reject_if: ->(pot) { pot[:option_type_id].blank? || pot[:position].blank? }
    )

    alias options product_option_types

    # Maps tags array to tag_list for API convenience.
    # @param tags [Array<String>]
    def tags=(tags)
      self.tag_list = tags
    end

    # Sets prices on the default variant.
    # Accepts array of { currency:, amount:, compare_at_amount: } hashes.
    def prices=(prices_params)
      find_or_build_default_variant.prices = prices_params
    end

    # Accepts both prefixed IDs and raw integer IDs. Only categories belonging to
    # the product's own store are assigned — ids from another store are dropped,
    # preventing cross-store category attachment. Decodes prefixed IDs, then calls
    # the generated setter via super.
    def category_ids=(ids)
      super(assignable_ids(Spree::Category, ids))
      @category_ids_assigned = true
    end

    # @return [Array<Integer>] the collections this product is hand-picked into
    def hand_picked_collection_ids
      product_collections.select(&:hand_picked?).map(&:collection_id)
    end

    # The collections this product is hand-picked into, as prefixed or raw
    # ids of its own store's collections. Memberships the collections' rules
    # created are kept: naming one makes it hand-picked, leaving it out leaves
    # it to the rules. Hand-picking lifts an exclusion; dropping a hand-pick
    # regenerates the collection, which brings the product back if its rules
    # still match.
    def collection_ids=(ids)
      picked_ids = assignable_ids(Spree::Collection, ids)
      @dropped_collection_ids = []

      product_collections.to_a.each do |membership|
        if picked_ids.include?(membership.collection_id)
          membership.reload if membership.marked_for_destruction?
          membership.source = 'manual'
        elsif membership.new_record?
          # Never saved, so there is nothing to destroy: drop it, and a later pick builds it again.
          product_collections.delete(membership)
        elsif membership.hand_picked?
          membership.mark_for_destruction
          @dropped_collection_ids << membership.collection_id
        end
      end

      (picked_ids - product_collections.map(&:collection_id)).each do |collection_id|
        product_collections.build(collection_id: collection_id, source: 'manual')
      end
      @picked_collection_ids = picked_ids
    end

    # The product's page on a storefront. Uses the slug in the store's default
    # locale: the path names no locale, and a storefront finds a product by
    # that slug in any locale but by a translated one only in its own.
    #
    # @param origin [String, nil] the storefront's origin, the store's
    #   storefront URL setting
    # @param market [Spree::Market, nil] with +locale+, prefixes the path with
    #   the market's `/{country}/{locale}`, as a product feed's links need
    # @param locale [String, nil]
    # @return [String, nil] nil when there is no storefront to link to
    def storefront_url(origin = store&.preferred_storefront_url.presence, market: nil, locale: nil)
      return if origin.blank?

      country = market&.default_country&.iso
      prefix = "/#{country.downcase}/#{locale}" if country && locale.present?
      "#{origin}#{prefix}/products/#{self[:slug]}"
    end

    self.whitelisted_ransackable_attributes = %w[
      description name slug discontinue_on status available_on created_at updated_at seller_id price gift_card
    ]

    # The default variant's base price in the current currency — what the
    # product lists show — so a list can filter on it like a column.
    ransacker :price, type: :decimal do |parent|
      prices = Spree::Price.arel_table
      Arel::Nodes::Grouping.new(
        prices.project(prices[:amount]).
          where(prices[:variant_id].eq(parent.table[:default_variant_id])).
          where(prices[:currency].eq(Spree::Current.currency)).
          where(prices[:price_list_id].eq(nil)).
          where(prices[:deleted_at].eq(nil)).
          take(1)
      )
    end
    self.whitelisted_ransackable_associations = %w[categories collections store channels variants default_variant tags labels
                                                   product_type product_categories option_types seller]
    # The storefront filters by tag, category and collection; every other hop
    # (variants, prices, channels) reaches back-office data, and variants lead
    # back to the product, which lets one filter chain joins without end.
    # Category predicates read `storefront_categories`: only what the channel
    # shows. Not collections: the Store API filters by collection through the
    # `in_collection` scope, which checks the collection is published on the
    # channel; a Ransack predicate on the association would skip that check.
    self.storefront_ransackable_associations = %w[tags categories]
    self.storefront_ransackable_association_aliases = { 'categories' => 'storefront_categories' }
    self.whitelisted_ransackable_scopes = %w[not_discontinued search_by_name in_taxon in_category in_categories in_collection price_between
                                             price_lte price_gte
                                             search in_stock out_of_stock with_option_value_ids

                                             ascend_by_price descend_by_price]
    # A shopper who may not see prices may not filter or sort by them either:
    # which products a price filter keeps, and their order under a price
    # sort, would give the prices away.
    PRICE_RANSACKABLE_ATTRIBUTES = %w[price].freeze
    PRICE_RANSACKABLE_SCOPES = %w[price_between price_lte price_gte ascend_by_price descend_by_price].freeze

    def self.ransackable_attributes(auth_object = nil)
      return super unless storefront_prices_hidden?(auth_object)

      super - PRICE_RANSACKABLE_ATTRIBUTES
    end

    def self.ransackable_scopes(auth_object = nil)
      return super unless storefront_prices_hidden?(auth_object)

      super - PRICE_RANSACKABLE_SCOPES
    end

    def self.storefront_prices_hidden?(auth_object)
      Spree::RansackableAttributes.restricted_audience?(auth_object) && Spree::Current.prices_hidden.present?
    end
    private_class_method :storefront_prices_hidden?

    self.ransackable_scope_types = {
      'in_taxon' => 'id', 'in_category' => 'id', 'in_collection' => 'id',
      'in_categories' => { list: 'id' }, 'with_option_value_ids' => { list: 'id' },
      'price_between' => %w[decimal decimal], 'price_lte' => 'decimal', 'price_gte' => 'decimal',
      'ascend_by_price' => 'boolean', 'descend_by_price' => 'boolean', 'search' => 'text'
    }

    # All product-level convenience attributes delegate to the default variant —
    # one target, no branching. Reads resolve the existing default variant
    # (nil-safe) and never build one as a side effect; only setters build on
    # demand, so `product.sku = ...` still works before the product is persisted.
    [
      :sku, :barcode, :weight, :height, :width, :depth, :dimensions_unit, :weight_unit,
      :price_in, :amount_in, :compare_at_amount_in,
      :cost_currency, :cost_price, :track_inventory
    ].each do |method_name|
      delegate method_name, to: :default_variant, allow_nil: true
      delegate :"#{method_name}=", to: :find_or_build_default_variant
    end

    # Read-only delegations: these have no product-level writer. Prices are
    # written per currency through the default variant's +set_price+.
    delegate :compare_at_price, :track_inventory?, :images, to: :default_variant, allow_nil: true

    # No state machine — status moves through the Spree::Products workflows
    # (docs/plans/6.0-service-workflows.md). has_status generates the `draft`
    # and `archived` scopes and every predicate, but never redefines what the
    # model already owns: `Product.active` stays the currency-aware scope from
    # Spree::ProductScopes rather than a plain status lookup.
    include Spree::HasStatus
    has_status(*ALL_STATUSES, default: :draft)

    # @deprecated Call Spree.product_activate_workflow — removed in 6.3.
    def activate!
      Spree::Deprecation.warn(
        'Spree::Product#activate! is deprecated and will be removed in Spree 6.3. Call Spree.product_activate_workflow instead.'
      )
      run_status_workflow(Spree.product_activate_workflow)
    end

    # @deprecated Call Spree.product_archive_workflow — removed in 6.3.
    def archive!
      Spree::Deprecation.warn('Spree::Product#archive! is deprecated and will be removed in Spree 6.3. Call Spree.product_archive_workflow instead.')
      run_status_workflow(Spree.product_archive_workflow)
    end

    # @deprecated Call Spree.product_draft_workflow — removed in 6.3.
    def draft!
      Spree::Deprecation.warn('Spree::Product#draft! is deprecated and will be removed in Spree 6.3. Call Spree.product_draft_workflow instead.')
      run_status_workflow(Spree.product_draft_workflow)
    end

    # @param changed [Array<Symbol>, nil] what changed about the products (see
    #   Spree::CollectionRule.reads); nil for everything
    def self.bulk_auto_match_collections(store, product_ids, changed: nil)
      collections = store.collections.automatic
      collections = collections.with_rule_types(Spree::CollectionRule.reading(changed)) if changed
      return if collections.none?

      products_to_auto_match_ids = store.products.not_deleted.not_archived.where(id: product_ids).ids
      changed = changed&.map(&:to_s)&.sort

      auto_match_collections_jobs = products_to_auto_match_ids.map do |product_id|
        Spree::Products::AutoMatchCollectionsJob.new(*[product_id, changed].compact).tap { |job| job.scheduled_at = 30.seconds.from_now }
      end

      ActiveJob.perform_all_later(auto_match_collections_jobs)
    end

    # The variant this product leads with: its price, its stock, and what the
    # add-to-cart button buys. On a product only the operator sells this is
    # simply the cheapest available variant; once sellers share the listing it
    # is whichever of their offers wins the buy box.
    #
    # Computed per read and never stored — it turns on price, stock and who is
    # currently selling, none of which hold still
    # (docs/plans/6.0-multi-vendor-marketplace.md, Decision 11).
    #
    # @param currency [String, nil]
    # @param option_value_ids [Array<String, Integer>, nil] narrows to one option
    #   combination, so a `Condition` option gives a new buy box and a used one
    # @return [Spree::Variant, nil]
    def buy_box_variant(currency: nil, option_value_ids: nil)
      currency ||= Spree::Current.currency
      key = [currency, option_value_ids]
      @buy_box_variants ||= {}
      return @buy_box_variants[key] if @buy_box_variants.key?(key)

      @buy_box_variants[key] = Spree::Dependencies.product_buy_box_service.constantize.call(
        product: self, currency: currency, option_value_ids: option_value_ids
      ).value
    end

    # The variant this product leads with in a currency: the buy-box winner,
    # else the default. One definition, because a caller that prices a page and
    # a caller that preloads for it must land on the same variant — otherwise
    # the preload misses and every row falls back to a query of its own.
    #
    # @param currency [String, nil]
    # @return [Spree::Variant, nil]
    def featured_variant(currency: nil)
      buy_box_variant(currency: currency) || default_variant
    end

    # Availability asks whether *anyone who is selling today* has this on the
    # shelf. It deliberately does not ask the buy box: the winner is picked
    # by price in one currency, and stock is a fact about the shelf, not about
    # pricing — a variant stocked but priced only in another currency is still
    # in stock. What it does share with the buy box is the seller test: a
    # variant from a seller who is suspended, still onboarding or away is not
    # for sale, so it cannot make the product available.
    def purchasable?
      return @purchasable unless @purchasable.nil?

      variants_to_check = sellable_variants
      Spree::Stock::Quantifier.preload(variants_to_check)
      @purchasable = variants_to_check.any?(&:purchasable?)
    end

    def in_stock?
      # Not memoized here: a discontinue date, a seller's holiday and stock can
      # each change while the product is held. Each variant memoizes its own
      # stock. A discontinued variant's stock cannot be bought, as
      # Product.in_stock reads it.
      sellable_variants.any? { |variant| !variant.discontinued? && variant.in_stock? }
    end

    def backorderable?
      sellable_variants.any?(&:backorderable?)
    end

    # The variants a shopper could actually buy from: every one whose seller
    # is selling today, first-party included. Reads the loaded association so
    # a serialized list resolves it from variants it already holds.
    #
    # @return [Array<Spree::Variant>]
    def sellable_variants
      variants.select do |variant|
        seller = variant.resolved_seller
        seller.nil? || seller.sellable?
      end
    end

    def on_sale?(currency)
      prices.find_all { |p| p.currency == currency && p.non_zero? }.any?(&:discounted?)
    end

    # The default variant is a persisted FK, but before the product is saved (or
    # if it somehow has no default set) fall back to the first variant —
    # including one built in memory via the delegated setters.
    # @return [Spree::Variant]
    def default_variant
      super || variants.first
    end

    def find_or_build_default_variant
      default_variant || variants.build
    end

    # "Does this product have more than one variant (i.e. options to choose from)?"
    # Uses the variant_count counter cache for performance.
    # @return [Boolean]
    def has_multiple_variants?
      return variants.size > 1 if variants.loaded?

      variant_count > 1
    end
    # @deprecated Use #has_multiple_variants? — will be removed in Spree 6.3.
    alias has_variants? has_multiple_variants?

    # Returns the product's media gallery.
    # Uses product-level media if present, otherwise falls back to variant images.
    # @return [ActiveRecord::Relation]
    def gallery_media
      return media if association(:media).loaded? ? media.any? : media.exists?

      variant_images
    end

    # Returns true if the product has any media (product-level or variant-level).
    # Uses counter cache for performance.
    # @return [Boolean]
    def has_media?
      return variant_images.any? if association(:variant_images).loaded?

      media_count.positive?
    end

    alias has_images? has_media?
    alias has_variant_images? has_media?

    # Returns the variant that should be used for displaying images.
    # Priority: default_variant > first variant with images
    # @return [Spree::Variant, nil]
    def variant_for_images
      @variant_for_images ||= find_variant_for_images
    end

    # @deprecated Read #gallery_media directly; removed in 6.3. Nothing in
    #   Spree calls this — a hover image is a storefront presentation choice,
    #   not something core should name.
    # @return [Spree::Media, nil]
    def secondary_image
      Spree::Deprecation.warn('Spree::Product#secondary_image is deprecated and will be removed in Spree 6.3. Use #gallery_media instead.')
      gallery_media.second
    end

    # @deprecated Use media_count instead
    def image_count
      media_count
    end

    # Updates primary_media_id to the first media item.
    # Checks product-level media first, then falls back to variant images.
    # Called when media is added, removed, or reordered.
    def update_thumbnail!
      # Fresh scopes, never the cached associations — this runs from a media
      # row's after_commit, where a loaded association is missing its siblings.
      candidates = media.reload.order(:position).presence || variant_images.reload.order(:position)
      # Only media that can draw as an image: `thumbnail_url` is rendered in an
      # <img> everywhere it's used, so a video with no still leaves no
      # thumbnail at all rather than a broken one.
      first_media = candidates.find(&:renderable_as_image?)

      update_column(:primary_media_id, first_media&.id)
    end

    # Finds first variant with media using preloaded data when available.
    # @return [Spree::Variant, nil]
    def find_variant_with_images
      return variants.find(&:has_media?) if variants.loaded?

      variants.joins(:images).first
    end

    # Returns the short description for the product
    # @return [String]
    def storefront_description
      description
    end

    # An explicit write replaces the automatic default, which then no longer
    # follows the store.
    def tax_category=(value)
      @tax_category_defaulted = false
      @tax_category = nil
      super
    end

    def tax_category_id=(value)
      @tax_category_defaulted = false
      @tax_category = nil
      super
    end

    # Returns tax category for Product
    # @return [Spree::TaxCategory, nil]
    def tax_category
      @tax_category ||= super || TaxCategory.default(assignable_store)
    end

    def first_or_default_variant(currency)
      if !has_variants?
        default_variant
      elsif first_available_variant(currency).present?
        first_available_variant(currency)
      else
        variants.first
      end
    end

    # The first variant a shopper can actually buy, in this currency.
    #
    # Position order, deliberately — this is "the first one that works", not
    # the buy box's ranked winner. What it does borrow from the buy box is the
    # seller check: a variant from a seller who is suspended, still onboarding
    # or away is not for sale, so it cannot be what the product displays.
    def first_available_variant(currency)
      variants_to_check = sellable_variants
      Spree::Stock::Quantifier.preload(variants_to_check)
      variants_to_check.find { |variant| variant.purchasable_in?(currency) }
    end

    # Whether the shop price differs between this product's variants. Reads
    # base prices only: a price list's rows are what one audience pays under an
    # agreement, and a ladder holds several rows for one variant, so counting
    # them would report a product as varying when it does not
    # (docs/plans/6.0-volume-pricing.md).
    def price_varies?(currency)
      shop_prices(currency).map(&:amount).uniq.count > 1
    end

    def any_variant_available?(currency)
      first_available_variant(currency).present?
    end

    # returns the lowest price for the product in the given currency
    # prices are usually already loaded, so this should not trigger an extra query
    def lowest_price(currency)
      shop_prices(currency).min_by(&:amount)
    end

    # The prices this product is offered at publicly — one per variant. A price
    # list's rows are excluded: they are what one audience pays under an
    # agreement, so surfacing the cheapest of them as the product's "from"
    # price would quote every shopper a contract they are not party to.
    #
    # Filtered in memory rather than through a scope because callers have
    # already loaded the association, and a scope would re-query per product
    # in a listing.
    #
    # @param currency [String]
    # @return [Array<Spree::Price>]
    def shop_prices(currency)
      prices.find_all { |p| p.currency == currency && p.price_list_id.nil? && p.non_zero? }
    end

    # for adding products which are closely related to existing ones
    # define "duplicate_extra" for site-specific actions, eg for additional fields
    def duplicate
      Products::Duplicator.call(product: self)
    end

    # determine if product is available.
    # deleted products and products with status different than active
    # are not available
    def available?
      active? && !deleted? && (available_on.nil? || available_on <= Time.current)
    end

    # True when the product is currently offered as a pre-order: at least one
    # variant is sold before it is in stock (see {Variant#preorder?}).
    # Independent of publishing — a pre-order product is live in the catalog,
    # just flagged "buy now, ships later".
    # @return [Boolean]
    def preorder?
      default_variant.preorder? || variants.any?(&:preorder?)
    end

    # The latest "ships by" date across the product's pre-order variants, so a
    # storefront can show a single "ships by" promise for the product. Nil when
    # the product is not a pre-order. Scans the same sellable set {#preorder?}
    # consults (the master only counts when it is the sole, purchasable
    # variant), reading preloaded associations to avoid an N+1.
    # @return [ActiveSupport::TimeWithZone, nil]
    def preorder_ships_at
      candidates = has_variants? ? variants : [default_variant]
      candidates.select(&:preorder?).filter_map(&:preorder_ships_at).max
    end

    def discontinue!
      write_publication_date(:discontinue_on, Time.current)
      self.status = 'archived'
      save(validate: false)
    end

    def discontinued?
      !!discontinue_on && discontinue_on <= Time.current
    end

    # determine if any variant can be supplied
    def can_supply?
      variants.any?(&:can_supply?)
    end

    # determine if any variant is out of stock and backorderable
    def backordered?
      variants.any?(&:backordered?)
    end

    # Suitable for displaying only variants that has at least one option value.
    # There may be scenarios where an option type is removed and along with it
    # all option values. At that point all variants associated with only those
    # values should not be displayed to frontend users. Otherwise it breaks the
    # idea of having variants
    def variants_and_option_values(current_currency = nil)
      variants.active(current_currency).joins(:option_value_variants)
    end

    # Units purchasable now across every variant: on hand, less what orders
    # have taken and what checkouts are holding, at active locations, floored
    # at zero per variant. Infinite when any variant does not track inventory.
    def total_on_hand
      @total_on_hand ||= if any_variants_not_track_inventory?
                           BigDecimal::INFINITY
                         elsif variants.loaded?
                           variants.sum(&:total_on_hand)
                         else
                           # The same figure in one query: the per-variant floor
                           # needs the sums grouped before they are added up.
                           # Unordered, since the variants' position order cannot
                           # sit beside a GROUP BY on PostgreSQL. Holds count only
                           # while the store reserves stock, as on each variant.
                           levels = Spree::StockLevel.arel_table
                           purchasable = levels[:count_on_hand] - levels[:allocated_count]
                           purchasable -= levels[:reserved_count] if store_preference(:stock_reservations_enabled)
                           stock_levels.with_active_stock_location.unscope(:order).group(:variant_id).
                             sum(purchasable).values.sum { |count| [count, 0].max }
                         end
    end

    # @deprecated Use {#stock_levels}; removed in 6.3.
    def stock_items
      Spree::Deprecation.warn('Spree::Product#stock_items is deprecated and will be removed in Spree 6.3. Use #stock_levels instead.')
      stock_levels
    end

    # @deprecated Use #default_variant — the master variant is being removed in Spree 6.3.
    def master
      Spree::Deprecation.warn('Spree::Product#master is deprecated and will be removed in Spree 6.3. Use #default_variant instead.')
      default_variant
    end

    # @deprecated Use #variants — will be removed in Spree 6.3.
    def variants_including_master
      Spree::Deprecation.warn('Spree::Product#variants_including_master is deprecated and will be removed in Spree 6.3. Use #variants instead.')
      variants
    end

    # @deprecated Use #default_variant_id — will be removed in Spree 6.3.
    def master_id
      default_variant_id
    end

    # The product's primary category — the first manually-assigned category.
    # Renamed from #main_taxon in 6.0.
    def primary_category
      return if categories_count.zero?

      @primary_category ||= categories.first
    end

    # @deprecated Use {#primary_category}.
    def main_taxon
      Spree::Deprecation.warn('Spree::Product#main_taxon is deprecated and will be removed in Spree 6.3. Use #primary_category instead.')
      primary_category
    end

    def any_variant_in_stock_or_backorderable?
      if has_variants?
        variants.in_stock_or_backorderable.not_discontinued.exists?
      else
        default_variant.in_stock_or_backorderable?
      end
    end

    # Check if the product is digital by checking if any of its shipping methods are digital delivery
    # This is used to determine if the product is digital and should have a digital delivery price
    # instead of a physical shipping price. The profile kind declares it —
    # capabilities are never stated twice.
    #
    # @return [Boolean]
    def digital?
      # Memoized via nil-check: MemoizedData resets caches by assigning nil.
      return @digital unless @digital.nil?

      @digital = !!resolved_delivery_profile&.digital?
    end

    # The profile that governs this product. The association is required for
    # new records; the store-default fallback covers rows predating the
    # backfill (never expected in practice, cheap to be safe about).
    #
    # @return [Spree::DeliveryProfile, nil]
    def resolved_delivery_profile
      # Memoized via nil-check, like +digital?+ above: the store-default branch
      # is an uncached lookup, and every variant on the product asks.
      return @resolved_delivery_profile unless @resolved_delivery_profile.nil?

      @resolved_delivery_profile = delivery_profile || (store && Spree::DeliveryProfile.default_for(store))
    end

    # Re-matches the product against its store's collection rules in the
    # background. Writes of the same kind landing within the wait share one job.
    #
    # @param changed [Array<Symbol>, nil] what changed about the product (see
    #   Spree::CollectionRule.reads): only collections with a rule that reads
    #   it are re-evaluated. nil for every collection with rules
    # @return [void]
    def auto_match_collections(changed: nil)
      return if deleted?
      return if store.nil?

      changed = changed&.map(&:to_s)&.sort
      # Fails open: an unreachable cache reads as no pending job.
      return if Rails.cache.read(self.class.auto_match_collections_pending_key(store_id, id, changed))

      collections = store.collections.automatic
      collections = collections.with_rule_types(Spree::CollectionRule.reading(changed)) if changed
      return unless collections.exists?

      Spree::Products::AutoMatchCollectionsJob.set(wait: 30.seconds).perform_later(*[id, changed].compact)
      Rails.cache.write(self.class.auto_match_collections_pending_key(store_id, id, changed), true, expires_in: 30.seconds)
    end

    # Marks a queued re-match job; the job clears it before reading the
    # product, so an edit made after that read queues a job of its own.
    # @return [String]
    def self.auto_match_collections_pending_key(store_id, product_id, changed = nil)
      "spree/auto_match_collections/#{store_id}/#{product_id}/#{changed ? Array(changed).join('+') : 'all'}"
    end

    # @param seller [Spree::Seller, nil] the seller exporting their own
    #   products, whose rows cover only their own locations; nil for the
    #   operator, whose rows cover the marketplace's and the product's seller's
    # @param default_stock_location [Spree::StockLocation, nil] the location
    #   the full rows carry; further locations get stock-only rows. The
    #   store's default when nil
    # @param custom_field_definitions [Array<Spree::CustomFieldDefinition>, nil]
    #   the export's custom field columns; every definition of the store when nil
    def to_csv(store = nil, seller: nil, default_stock_location: nil, custom_field_definitions: nil)
      store ||= self.store
      # Through the shared helper so the value row is built from exactly the
      # definitions, in exactly the order, that Export#custom_fields_headers
      # used for the header row — a mismatch shifts every value column.
      custom_field_values = custom_fields_for_csv(self, store, custom_field_definitions)
      categories_for_csv ||= categories.reorder(depth: :desc).first(3).pluck(:pretty_name)
      categories_for_csv.fill(nil, categories_for_csv.size...3)

      csv_lines = []
      all_variants = variants.to_a
      default_currency = store.default_currency
      additional_currencies = store.supported_currencies_list.map(&:iso_code) - [default_currency]
      # A seller's rows never read the marketplace's warehouse.
      default_stock_location ||= store.default_stock_location unless seller

      # Primary rows in the store's default currency
      all_variants.each_with_index do |variant, index|
        csv_lines << Spree::CSV::ProductVariantPresenter.new(self, variant, index, [], categories_for_csv, store,
                                                             custom_field_values, default_stock_location: default_stock_location || false).call
      end

      # Price-only rows for each additional currency
      additional_currencies.each do |currency|
        all_variants.each do |variant|
          next unless variant.amount_in(currency)

          csv_lines << Spree::CSV::ProductVariantPresenter.new(self, variant, 0, [], [], store,
                                                               [], currency).call
        end
      end

      csv_lines + stock_only_csv_lines(all_variants, store, seller, default_stock_location)
    end

    def to_translation_csv(store = nil, locales = [])
      locales.filter_map do |locale|
        # Only export if at least one field has a translation for this locale
        has_translation = Spree::CSV::ProductTranslationPresenter::TRANSLATABLE_FIELDS.any? do |field|
          get_field_with_locale(locale, field).present?
        end

        Spree::CSV::ProductTranslationPresenter.new(self, locale).call if has_translation
      end
    end

    # The fields customers fill in when buying this product, in its type's
    # order: the shopper-writable line item definitions its type lists. Read
    # through the type's rows, so a preloaded (or lazily preloaded) type costs
    # no query.
    #
    # @return [Array<Spree::CustomFieldDefinition::ForProductType>]
    def line_item_custom_field_definitions
      return [] if product_type.nil?

      product_type.product_type_custom_field_definitions.
        select { |row| row.line_item_field? && row.custom_field_definition.storefront_writable? && row.custom_field_definition.storefront_visible? }.
        map(&:definition_for_product)
    end

    # Whether any order has bought one of its variants, deleted ones included.
    # A sold product can no longer be switched to or from a gift card.
    #
    # @return [Boolean]
    def sold?
      Spree::LineItem.where(variant_id: Spree::Variant.with_deleted.where(product_id: id)).where.not(order_id: nil).exists?
    end

    private

    # Lists the product is priced on, read before its variants and their
    # prices go. A catalog-owned list is left out: the catalog announces the
    # product leaving its assortment as `catalog_product.deleted`.
    def remember_price_lists
      @departed_price_lists = Spree::PriceList.standalone.where(id: prices.select(:price_list_id)).to_a
    end

    def announce_price_list_departures
      @departed_price_lists&.each { |price_list| price_list.register_departed_products([id]) }
    end

    # Stock-only rows for every other location the importer can name back. A
    # row the import cannot route to its variant is left out: with no SKU it
    # would land on the default variant.
    def stock_only_csv_lines(all_variants, store, seller, default_stock_location)
      location_owner_ids = seller ? [seller.id] : [nil, seller_id].uniq
      all_variants.select { |variant| variant.should_track_inventory? && (variant.sku.present? || variant == default_variant) }.
        flat_map do |variant|
          variant.stock_levels.sort_by(&:id).filter_map do |stock_level|
            location = stock_level.stock_location
            next if location.nil? || location == default_stock_location
            next unless location.store_id == store.id && location_owner_ids.include?(location.seller_id)
            # A seller's import refuses an inactive location, so their file leaves it out.
            next if seller && !location.active?
            next if stock_level.count_on_hand.zero?

            Spree::CSV::ProductVariantPresenter.new(self, variant, 0, [], [], store, stock_level: stock_level).call
          end
        end
    end

    # Determines which variant should be used for displaying media.
    # Priority: default_variant > first variant with media
    def find_variant_for_images
      return default_variant if default_variant&.has_media?
      return find_variant_with_images if has_media?

      nil
    end

    # Additive, unlike the legacy prototype callback which replaced both sets —
    # the type seeds the product when attached (creation, later assignment,
    # reassignment) and never removes anything; detaching seeds nothing.
    # The already-linked sets come from the join tables in one query each: the
    # cached associations can be stale here (pending variants insert option-type
    # joins through product_option_types within the same save).
    def sync_associations_from_product_type
      return unless product_type

      missing_option_type_ids = product_type.option_type_ids - product_option_types.pluck(:option_type_id)
      Spree::OptionType.where(id: missing_option_type_ids).each { |option_type| option_types << option_type }

      # Scoped to the product's own store, matching `category_ids=`: a type
      # pointing at another store's category must not drag it onto the product.
      missing_category_ids = product_type.category_ids - product_categories.pluck(:category_id)
      Spree::Category.for_store(assignable_store).where(id: missing_category_ids).
        each { |category| categories << category }
    end

    def any_variants_not_track_inventory?
      return true unless store_preference(:track_inventory_levels)

      if variants.loaded?
        variants.any? { |v| !v.track_inventory? }
      else
        variants.where(track_inventory: false).exists?
      end
    end

    # Every product must have at least one variant. If none was built via the
    # delegated setters or supplied as nested attributes, create an empty one.
    def ensure_default_variant
      variants.create! if variants.empty?
    end

    def set_default_variant
      return if default_variant_id.present?

      first_variant = preferred_default_variant
      update_column(:default_variant_id, first_variant.id) if first_variant
    end

    # Re-point the default variant when the current one has been removed. Sticky
    # otherwise — an in-stock change never re-points (see the plan's open question).
    def auto_promote_default_variant
      current = association(:default_variant).reader
      return if current && current.deleted_at.nil?

      next_variant = preferred_default_variant(reload: true)
      update_column(:default_variant_id, next_variant&.id) if next_variant && next_variant.id != default_variant_id
    end

    # The product's public identity — its headline price, its SKU, and the
    # Omnibus `prior_price`, which is a compliance claim about this shop's own
    # pricing history. Where the operator sells the item themselves that is the
    # listing that should speak for the product, not whichever seller happens
    # to sort first.
    def preferred_default_variant(reload: false)
      candidates = reload ? variants.reload : variants
      candidates.detect { |variant| variant.resolved_seller_id.nil? } || candidates.first
    end

    def assign_default_tax_category
      return unless new_record? && self[:tax_category_id].blank?

      apply_default_tax_category
    end

    # A store change before the first save carries an automatic default along,
    # even through a store with no default of its own.
    def reassign_default_tax_category
      apply_default_tax_category if @tax_category_defaulted
    end

    def apply_default_tax_category
      self.tax_category = Spree::TaxCategory.default(assignable_store)
      @tax_category_defaulted = true
    end

    def stamp_template_delivery_profile
      return if delivery_profile_id.present?

      self.delivery_profile_id = product_type&.delivery_profile_id ||
        (store && Spree::DeliveryProfile.default_for(store)&.id)
    end

    # Delivery reads its own column, so the flag sets digital delivery and the
    # card never creates a shipment. Promotions (#discountable?) and tax
    # (Spree::TaxProvider::Base#taxable_item?) read the flag itself.
    def apply_gift_card_rules
      self.delivery_profile = gift_card_delivery_profile if store && !delivery_profile&.digital?
    end

    # Under the store's lock, so two first gift card products in a store
    # cannot both seed a digital profile.
    def gift_card_delivery_profile
      Spree::DeliveryProfiles::Digital.find_by(store: store) || store.with_lock do
        Spree::DeliveryProfiles::Digital.find_by(store: store) || begin
          Spree::Seeds::DigitalDelivery.call(store: store)
          Spree::DeliveryProfiles::Digital.find_by(store: store)
        end
      end
    end

    def stop_tracking_gift_card_inventory
      variants.select { |variant| variant.track_inventory? || variant[:delivery_profile_id] }.
        each { |variant| variant.update!(track_inventory: false, delivery_profile_id: nil) }
    end

    # Neither the product nor any of its listings may be a seller's.
    def gift_card_must_belong_to_operator
      errors.add(:gift_card, :seller_not_allowed) if seller_id.present? || (persisted? && variants.where.not(seller_id: nil).exists?)
    end

    def gift_card_fixed_once_sold
      errors.add(:gift_card, :already_sold) if sold?
    end

    def delivery_profile_must_belong_to_store
      return if delivery_profile.nil? || store.nil?
      return if delivery_profile.store_id == store_id

      errors.add(:delivery_profile, :invalid)
    end

    # Reads the association, not #tax_category, which falls back to the
    # store's default.
    # A variant's own category is checked when it is written, so moving the
    # product to another store is the one way it could end up foreign. Loading
    # the variants merges in what this save will write, nested changes included.
    def variant_tax_categories_must_belong_to_store
      category_ids = variants.reject(&:marked_for_destruction?).filter_map { |variant| variant[:tax_category_id] }.uniq
      return if category_ids.empty?

      errors.add(:tax_category, :invalid) if store.tax_categories.with_deleted.where(id: category_ids).count < category_ids.size
    end

    # A seller from another store would put one store's catalog inside another
    # store's seller — and every seller-scoped read is rooted in exactly that
    # association.
    def seller_must_belong_to_store
      return if seller.nil? || store.nil?
      return if seller.store_id == store_id

      errors.add(:seller, :invalid)
    end

    def ensure_not_in_complete_orders
      if orders.complete.any?
        errors.add(:base, :cannot_destroy_if_attached_to_line_items)
        throw(:abort)
      end
    end

    def discontinue_on_must_be_later_than_make_active_at
      if discontinue_on < make_active_at
        errors.add(:discontinue_on, :invalid_date_range)
      end
    end

    # Mirrors the machine's bang events: an illegal move raised.
    def run_status_workflow(workflow)
      result = workflow.call(product: self)

      if result.failure?
        # ResultError#to_s unwraps an ActiveModel::Errors into its full
        # messages; its `value` would inspect the object into the message.
        errors.add(:base, result.error.to_s)
        raise ActiveRecord::RecordInvalid, self
      end

      true
    end

    def apply_collection_picks
      Spree::CollectionExclusion.where(product_id: id, collection_id: @picked_collection_ids).delete_all if @picked_collection_ids.any?
      Spree::Collection.automatic.where(id: @dropped_collection_ids).find_each(&:enqueue_regenerate_products) if @dropped_collection_ids.any?
      @picked_collection_ids = @dropped_collection_ids = nil
    end

    # Names what this save changed that a collection rule can read. A new
    # product, and one entering or leaving the archive, is matched against
    # every rule: archived products belong to no rule-based collection.
    def auto_match_collections_after_save
      category_ids_assigned = @category_ids_assigned
      @category_ids_assigned = nil
      return auto_match_collections if previously_new_record? || saved_change_to_status&.include?('archived')

      changed = COLLECTION_FACTS_BY_COLUMN.values_at(*saved_changes.keys).compact
      changed << :tags if tag_list_previously_changed?
      changed << :categories if category_ids_assigned
      auto_match_collections(changed: changed) if changed.any?
    end
  end
end
