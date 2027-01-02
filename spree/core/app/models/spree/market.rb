module Spree
  class Market < Spree.base_class
    has_prefix_id :mkt

    include Spree::SingleStoreResource
    include Spree::HasListPosition

    acts_as_paranoid
    acts_as_list scope: :store_id

    # What product feeds regenerate on (docs/plans/6.2-product-feeds.md). No
    # webhook endpoint receives them.
    publishes_lifecycle_events
    publishes_events :created, :updated, :deleted, webhook: false

    self.whitelisted_ransackable_attributes = %w[currency default_locale]
    search_by :name

    #
    # Associations
    #
    belongs_to :store, class_name: 'Spree::Store', touch: true, inverse_of: :markets
    # The company that sells in this market. A market with none uses the
    # store's default (docs/plans/6.1-invoices-and-receipts.md, Decision 12).
    belongs_to :business_entity, class_name: 'Spree::BusinessEntity', optional: true, inverse_of: :markets
    has_many :market_countries, class_name: 'Spree::MarketCountry', dependent: :destroy, autosave: true

    # Countries are reference data, so this reads the join rows' codes back
    # through the registry rather than being a has_many :through.
    # @return [Array<Spree::Country>]
    # Skips rows already marked for destruction, so `validates :countries,
    # presence: true` sees what the market will hold after save rather than
    # what it holds mid-assignment — otherwise emptying a market would pass
    # validation and then delete every join row.
    def countries
      market_countries.reject(&:marked_for_destruction?).
        filter_map { |join| Spree::Country.by_iso(join.country_code) }.sort_by(&:name)
    end

    # @param values [Array<Spree::Country>]
    def countries=(values)
      self.country_codes = Array(values).map { |country| country.respond_to?(:iso) ? country.iso : country.to_s }
    end
    # Placed orders keep their market when it is deleted: it is only soft
    # deleted, and an order reads it back for its withdrawal period and return
    # window. Draft orders are still being priced, so they are released and
    # pick a live market on their next save, as carts do.
    has_many :orders, class_name: 'Spree::Order', dependent: nil, inverse_of: :market
    has_many :draft_orders, -> { drafts }, class_name: 'Spree::Order', dependent: :nullify, inverse_of: :market
    # A feed of a deleted market lists nothing until the merchant picks another.
    has_many :data_feeds, class_name: 'Spree::DataFeed', dependent: :nullify, inverse_of: :market
    has_many :data_feed_files, class_name: 'Spree::DataFeedFile', dependent: :destroy, inverse_of: :market

    #
    # Preferences
    #
    # How long after an order completes a customer may open a return or
    # exchange. Per market because this is a legal question before a
    # merchandising one — the EU right of withdrawal is 14 days minimum,
    # US practice is the merchant's choice. Nil means no limit.
    #
    # Enforced by Spree::Returns::EligibilityValidator, which staff bypass;
    # a store replaces that handler to express anything more elaborate.
    # Nullable so nil survives as "no limit" — an integer preference without
    # it collapses nil to 0, which would reject every return.
    preference :return_window_days, :integer, default: 30, nullable: true

    # The statutory cooling-off period. Deliberately separate from
    # `return_window_days`: that one is merchant policy running from purchase,
    # this is a legal right running from the moment the buyer takes delivery,
    # and merchants routinely set the former to 30 days as goodwill. Reusing
    # one for the other would publish a goodwill figure as a statutory notice
    # and count it from the wrong event.
    #
    # 14 days is the EU floor (Consumer Rights Directive 2011/83/EU Art. 9).
    # Nil disables the notice for markets with no such right.
    preference :withdrawal_period_days, :integer, default: 14, nullable: true

    exposes_preferences :return_window_days, :withdrawal_period_days

    #
    # Validations
    #
    validates :store, presence: true
    validates :preferred_return_window_days,
              numericality: { only_integer: true, greater_than: 0, allow_nil: true }
    validates :preferred_withdrawal_period_days,
              numericality: { only_integer: true, greater_than: 0, allow_nil: true }
    validates :name, presence: true, uniqueness: { scope: spree_base_uniqueness_scope + [:store_id] }
    # An unregistered class name would only fail at checkout, when a customer is
    # waiting on a total. The list is read at validation time so a provider gem
    # loaded after boot still counts.
    normalizes :tax_provider, with: ->(value) { Spree::ApiTyped.class_name_for(Spree.tax_providers, value) }
    validates :tax_provider,
              inclusion: { in: ->(_market) { Spree.tax_providers.map(&:to_s) } },
              allow_blank: true
    validates :currency, presence: true
    normalizes :default_locale, with: ->(value) { value.to_s.strip.presence }
    validates :default_locale, presence: true
    validates_with Spree::LocaleCodesValidator, attributes: %i[default_locale supported_locales]
    validates :countries, presence: true

    #
    validate :business_entity_belongs_to_store

    # Callbacks
    #
    # Set by Stores::Markets#ensure_default_market — the store-creation
    # bootstrap market skips the shipping-coverage check (no delivery setup
    # can exist for a store that is still being created).
    attr_accessor :bootstrap_default

    before_save :ensure_single_default
    before_destroy :ensure_can_be_deleted
    after_commit :sync_price_list_currencies, on: %i[create update], if: :saved_change_to_currency?

    #
    # Scopes
    #
    scope :default, -> { where(default: true) }

    # Find the market that contains the given country for a store
    #
    # @param country [Spree::Country] the country to look up
    # @param store [Spree::Store] the store to scope to
    # @return [Spree::Market, nil]
    def self.for_country(country, store:)
      return nil unless country && store

      iso = (country.respond_to?(:iso) ? country.iso : country).to_s.strip.upcase
      return if iso.blank?

      joins(:market_countries)
        .where(store_id: store.id)
        .where(spree_market_countries: { country_code: iso })
        .take
    end

    # Returns the default market for a store, or falls back to the first by position
    #
    # @param store [Spree::Store]
    # @return [Spree::Market, nil]
    def self.default_for_store(store)
      return nil unless store

      store.markets.default.first || store.markets.order(:position).first
    end

    # Returns the first country by name from this market's countries
    #
    # @return [Spree::Country, nil]
    def default_country
      countries.first
    end

    # The tax engine that computes for this market. A fresh instance per call:
    # providers are stateless and argless, so the market selects which class
    # rather than constructing state — everything request-specific arrives as an
    # argument to the provider's own methods.
    #
    # @return [Spree::TaxProvider::Base]
    def tax_provider_instance
      tax_provider_class.new
    end

    # @return [Class<Spree::TaxProvider::Base>]
    def tax_provider_class
      (tax_provider.presence || Spree.default_tax_provider.to_s).constantize
    end

    # Returns supported locales as an array, always including default_locale
    #
    # @return [Array<String>]
    def supported_locales_list
      @supported_locales_list ||= (supported_locales.to_s.split(',').map(&:strip) << default_locale).compact_blank.uniq.sort
    end

    # Accepts an Array of locale codes and persists them as a comma-separated
    # string on the `supported_locales` column. Strings are still accepted
    # verbatim so legacy callers (the Rails admin form, raw seed scripts)
    # keep working.
    #
    # @param value [Array<String>, String, nil]
    def supported_locales=(value)
      @supported_locales_list = nil
      normalized = value.is_a?(Array) ? value.map { |code| code.to_s.strip }.reject(&:empty?).uniq.join(',') : value
      super(normalized)
    end

    # Read companion for `country_codes=`. Returns the sorted list of ISO codes
    # currently assigned to the market.
    #
    # @return [Array<String>]
    # Reads through +countries+ rather than the join rows: assigning
    # +country_codes=+ replaces that collection, which would leave a cached
    # market_countries association reporting the old set.
    def country_codes
      countries.filter_map(&:iso).sort
    end

    # Accepts an Array of 2-letter ISO codes and resolves them to the matching
    # `Spree::Country` records, replacing the market's countries. Unknown codes
    # are silently dropped — the `validates :countries, presence: true` covers
    # the "every ISO was bogus" case.
    #
    # @param values [Array<String>]
    # The single writer for a market's countries — +countries=+ routes here.
    # Unknown codes are dropped; the presence validation covers the case where
    # every one of them was bogus.
    def country_codes=(values)
      isos = Array(values).compact.map { |value| value.to_s.upcase }.reject(&:blank?).uniq
      isos = isos.select { |iso| Spree::Country.by_iso(iso) }

      existing = market_countries.index_by(&:country_code)

      market_countries.each { |join| join.mark_for_destruction unless isos.include?(join.country_code) }
      (isos - existing.keys).each { |iso| market_countries.build(country_code: iso) }
    end

    # The stock locations that can supply this market on the channel: active
    # ones the channel serves, that a delivery method offered to their seller
    # ships from to one of the market's countries, or anywhere. Store pickup has
    # no destination, so it counts only where a counter in one of those countries
    # holds the stock or accepts it from other locations.
    #
    # @param channel [Spree::Channel]
    # @param delivery_profile_id [Integer, nil] counts only that profile's
    #   delivery methods, as a product in it can use no others
    # @return [Array<Spree::StockLocation>]
    def stock_locations_shipping_here(channel, delivery_profile_id: nil)
      methods = Spree::DeliveryMethod.storefront_visible.where(store_id: store_id).
                includes(delivery_origin_group: :delivery_origin_group_locations)
      methods = methods.where(delivery_profile_id: delivery_profile_id) if delivery_profile_id
      zone_ids = Spree::DeliveryZoneMember.where(country_code: country_codes).distinct.pluck(:delivery_zone_id)
      methods = methods.select { |method| method.pickup? || method.delivery_zone_id.nil? || zone_ids.include?(method.delivery_zone_id) }
      counters = methods.select(&:pickup?).index_with do |method|
        method.available_pickup_locations.where(country_code: country_codes).to_a
      end

      channel.served_stock_locations.active.select do |location|
        methods.any? do |method|
          next false unless method.offered_to_seller?(location.seller_id) && method.serves_location?(location)

          !method.pickup? || counters[method].any? { |counter| counter == location || counter.pickup_stock_policy == 'any' }
        end
      end
    end

    # Returns true when the market is safe to delete. A market cannot be deleted
    # if it is the default market or the only market in the store, since
    # Spree::Current.currency would have no fallback.
    #
    # @return [Boolean]
    def can_be_deleted?
      !default? && !last_in_store?
    end

    private

    def last_in_store?
      !self.class.where(store_id: store_id).where.not(id: id).exists?
    end

    def ensure_single_default
      return unless default? && default_changed?

      self.class.where(store_id: store_id, default: true).where.not(id: id).update_all(default: false)

      # The demotion happens via update_all — drop the owning store's cached
      # associations so same-instance reads see the new default immediately.
      if store && !store.destroyed?
        store.association(:default_market).reset
        store.association(:markets).reset if store.association_cached?(:markets)
      end
    end

    # A new currency has to reach every price list of the store, or the
    # price spreadsheet shows the lists as empty in it
    # (Spree::PriceLists::SyncCurrenciesJob).
    def sync_price_list_currencies
      Spree::PriceLists::SyncCurrenciesJob.perform_later(store_id)
    end

    def ensure_can_be_deleted
      # Cascading from the store's own destruction — the default/last-market
      # guards only protect live stores.
      return if destroyed_by_association
      return if can_be_deleted?

      if default?
        errors.add(:base, :cannot_destroy_default_market)
      else
        errors.add(:base, :cannot_destroy_last_market)
      end
      throw(:abort)
    end

    def business_entity_belongs_to_store
      return if business_entity_id.nil? || business_entity&.store_id == store_id

      errors.add(:business_entity, :invalid)
    end
  end
end
