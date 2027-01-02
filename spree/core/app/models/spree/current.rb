module Spree
  # Thread-safe, per-request attributes for the current store context.
  #
  # All attributes are automatically reset between requests by Rails.
  # Fallback chains ensure sensible defaults when attributes are not explicitly set.
  class Current < ::ActiveSupport::CurrentAttributes
    attribute :store, :channel, :market, :currency, :locale, :content_locale, :tax_country, :price_lists, :applicable_catalogs, :applicable_catalog_groups, :quantity_rules_resolvers, :standing_companies, :global_pricing_context, :provider_cache, :integrations
    attribute :storefront_category_ids, :storefront_origin
    # The customer a request reads the catalog for and the company it names for
    # them, set together by {#buy_for}.
    attribute :buying_customer, :buying_company
    # True while a storefront request comes from a guest on a channel that
    # hides prices. Shoppers then may not filter or sort products by price,
    # since which products a filter keeps would tell the prices apart.
    attribute :prices_hidden
    # Latch for the cross-store leak tripwire — see #store= below. Lives here
    # so it clears exactly when the store context does, which Rails does per
    # request and per job.
    attribute :store_scope_guard_armed

    # Who is acting in this request or job: a staff member, an API key, an
    # app. Every event published meanwhile carries it in its metadata, so a
    # subscriber that runs after commit still knows who did the step
    # (docs/plans/6.1-order-timeline.md).
    attribute :actor
    attribute :abandoned_cart_cutoff

    # Scratch space for provider strategies to memoize a call across the
    # request — part of the delivery rate provider contract (nothing in core
    # writes to it): a carrier gem keys its quote here so several delivery
    # methods sharing one carrier cost a single API round-trip rather than
    # one each. Keys must be namespaced by the provider (see the custom
    # delivery rate provider guide).
    # @return [Hash]
    def provider_cache
      super || (self.provider_cache = {})
    end

    # Declaring a store context arms the cross-store leak tripwire for the
    # rest of this unit of work — a request, a job, a webhook — so the guard
    # follows the context rather than a list of entry points
    # (docs/plans/6.0-store-context-and-first-run-setup.md). Work that never
    # declares a store is left alone: it reads the default store through the
    # fallback below, which is not a scoping claim to check.
    def store=(value)
      Spree::StoreScopeGuard.arm! if value
      self.abandoned_cart_cutoff = nil
      self.storefront_origin = nil
      super
    end

    # The current store's storefront URL setting, read once
    # per request: every product a response lists links to it. False stands
    # for a store with none, so that answer is kept too.
    # @return [String, nil]
    def storefront_origin
      origin = super
      origin = self.storefront_origin = store&.preferred_storefront_url.presence || false if origin.nil?
      origin || nil
    end

    # The current store's abandoned-cart cutoff, worked out once for the unit
    # of work, so a list's statuses and its status filter judge every cart by
    # the same instant.
    # @return [Time]
    def abandoned_cart_cutoff
      super || (self.abandoned_cart_cutoff = store.abandoned_cart_cutoff)
    end

    # Returns the current store, falling back to the default store.
    # @return [Spree::Store]
    def store
      super || Spree::Store.default
    end

    # Runs the block in +store+ from a clean context: nothing a previous store
    # resolved (channel, market, currency, integrations, pricing) carries in,
    # and nothing resolved inside leaks out. For work that walks several
    # stores in one unit of work, such as an installation-wide sweep job; a
    # request or a single-store job assigns #store once instead.
    #
    # The store scope guard stays armed afterwards, like any other store
    # declaration in this unit of work.
    #
    # @param store [Spree::Store]
    # @return [Object] the block's result
    def with_store(store)
      previous = attributes

      begin
        self.attributes = {}
        self.store = store
        # Who is acting does not change with the store.
        self.actor = previous[:actor]
        yield
      ensure
        self.attributes = previous.merge(store_scope_guard_armed: store_scope_guard_armed)
      end
    end

    def channel
      super || (self.channel = store&.default_channel)
    end

    # Returns the current market, falling back to the store's default market.
    # @return [Spree::Market, nil]
    def market
      super || store&.default_market
    end

    # Returns the current currency.
    # Fallback: market currency -> store default currency.
    # @return [String] currency ISO code, e.g. +"USD"+
    def currency
      super || market&.currency || store&.default_currency
    end

    # Returns the current locale.
    # Fallback: market default locale -> store default locale -> I18n default.
    # @return [String] locale code, e.g. +"en"+, +"de"+
    def locale
      super || market&.default_locale.presence || store&.default_locale.presence || I18n.default_locale.to_s
    end

    # Returns the locale that base (untranslated) record columns are authored
    # in for the current request — the current store's default locale. It is
    # assigned per request alongside +I18n.locale+ and must never be written
    # to the process-global +I18n.default_locale+, which every thread in the
    # server process shares. Outside a request it falls back to the
    # application default locale.
    # @return [String] locale code, e.g. +"en"+, +"de"+
    def content_locale
      super.presence || I18n.default_locale.name
    end

    # Runs the block with +content_locale+ assigned, for work outside a request
    # that reads a store's content in that store's own locales — an export, a
    # mailer, a search document builder. Nothing assigns the content locale
    # there, so base columns would be read as the application's default locale
    # instead of the store's. Restores what was assigned before, which outside
    # a request is nothing.
    #
    # @param locale [String, Symbol, nil] locale code
    # @return [Object] the block's result
    def with_content_locale(locale)
      previous = attributes[:content_locale]
      # A code, not a locale object: the Mobility column fallback compares it
      # to the string form of the locale being read.
      self.content_locale = locale&.to_s
      yield
    ensure
      self.content_locale = previous
    end

    # The country whose tax applies while browsing, before any address exists.
    # Fallback: the market being browsed -> the store's own country. An order
    # in hand answers this better (Spree::Purchase::Taxation#tax_country reads
    # its address first); this is the storefront's answer without one.
    #
    # Assigns the resolved country the way #channel does, because the fallback
    # costs a query: a product listing builds one pricing context per variant,
    # and each would otherwise re-ask the market for its default country.
    # @return [Spree::Country, nil]
    def tax_country
      super || (self.tax_country = market&.default_country || store&.default_country)
    end

    # The current store's active integrations, loaded once per request.
    # Lazy — a request that never asks pays nothing — and assigned on first
    # read the way #tax_country is, because several consumers ask per request:
    # every integration-backed provider resolving credentials, and the
    # settings page checking availability across the whole registry.
    # @return [Array<Spree::Integration>]
    def integrations
      super || (self.integrations = store ? store.integrations.active.registered.to_a : [])
    end

    # Ids of the store's categories a shopper on the current channel may see
    # (Spree::Category.published_on), loaded once per request: a product
    # listing checks every product's categories against it.
    # @return [Set<Integer>]
    def storefront_category_ids
      super || (self.storefront_category_ids = store ? store.categories.published_on(channel).ids.to_set : Set.new)
    end

    # Returns the standalone (rule-matched) price lists in effect for the
    # global pricing context. Catalog-owned lists are excluded — pricing
    # reaches them through {#catalogs_for}.
    # @return [ActiveRecord::Relation<Spree::PriceList>]
    def price_lists
      super || begin
        context = global_pricing_context
        self.price_lists = Spree::PriceList.for_context(context)
      end
    end

    # Catalogs that apply to a buyer in this request, keyed by that buyer.
    # A store can have many catalogs; only the company / customer-group /
    # channel-default set is kept. Product listings price every variant
    # through a new resolver, so the first call loads the set and the rest
    # reuse it.
    #
    # @param company [Spree::Company, nil]
    # @param user [Object, nil]
    # @param channel [Spree::Channel, nil]
    # @return [Array<Spree::Catalog>]
    def catalogs_for(company: nil, user: nil, channel: nil)
      key = catalog_memo_key(company: company, user: user, channel: channel)
      applicable_catalogs[key] ||= catalog_groups_for(company: company, user: user, channel: channel).flatten
    end

    # The same catalogs grouped by precedence rank, which is what pricing
    # walks ({Spree::Catalog.groups_for_company}). The resolved form — the
    # flat set above is a cached flattening of it, never a second resolution.
    #
    # @param company [Spree::Company, nil]
    # @param user [Object, nil]
    # @param channel [Spree::Channel, nil]
    # @return [Array<Array<Spree::Catalog>>]
    def catalog_groups_for(company: nil, user: nil, channel: nil)
      key = catalog_memo_key(company: company, user: user, channel: channel)
      applicable_catalog_groups[key] ||= Spree::Catalog.groups_for_context(
        store: store, company: company, user: normalized_catalog_user(user), channel: channel || self.channel
      )
    end

    # @return [Hash]
    def applicable_catalogs
      super || (self.applicable_catalogs = {})
    end

    # @return [Hash]
    def applicable_catalog_groups
      super || (self.applicable_catalog_groups = {})
    end

    # The quantity-rule resolver for a buyer in this request, keyed the same
    # way their catalogs are.
    #
    # Request-scoped rather than per-caller because a serializer is built
    # fresh for every variant on a listing: a per-instance memo would reload
    # and re-hash each catalog's override rows once per row on the page.
    #
    # @param company [Spree::Company, nil]
    # @param user [Object, nil]
    # @param channel [Spree::Channel, nil]
    # @return [Spree::Catalogs::ResolveQuantityRules]
    def quantity_rules_resolver_for(company: nil, user: nil, channel: nil)
      key = catalog_memo_key(company: company, user: user, channel: channel)
      quantity_rules_resolvers[key] ||= Spree::Catalogs::ResolveQuantityRules.new(
        catalogs_for(company: company, user: user, channel: channel)
      )
    end

    # @return [Hash]
    def quantity_rules_resolvers
      super || (self.quantity_rules_resolvers = {})
    end

    # Reads the catalog for one of the companies this customer buys for, in
    # place of the only one they have. The caller has checked that they may
    # ({Spree::Company#purchase_refusal_for}). A cart keeps its own company.
    #
    # @param company [Spree::Company]
    # @param customer [Object]
    # @return [void]
    def buy_for(company, customer:)
      self.buying_company = company
      self.buying_customer = customer
    end

    # The company a customer unambiguously buys for in this request: the one
    # the request names ({#buy_for}), else the only one they have. Resolved
    # once: catalog resolution asks for it on every entry, and a product
    # listing prices every variant through that path — unmemoized it was two
    # queries per row.
    #
    # @param customer [Object, nil]
    # @return [Spree::Company, nil]
    def standing_company_for(customer)
      return nil if store.nil?
      # Checked before the cache, not only inside the lookup: the key is an
      # id, so an admin and a customer sharing one would otherwise share an
      # entry — whichever resolved first deciding for both.
      return nil unless customer.is_a?(Spree.customer_class)
      return buying_company if buying_company && buying_customer == customer && buying_company.store_id == store.id

      key = [store.id, customer.id]
      return standing_companies[key] if standing_companies.key?(key)

      standing_companies[key] = Spree::Company.sole_standing_for(store: store, customer: customer)
    end

    # @return [Hash]
    def standing_companies
      super || (self.standing_companies = {})
    end

    # Drops everything derived from the catalog set, so a write in this
    # request is not read back through a memo it has already superseded.
    # One call rather than a list every caller has to keep in step.
    # @return [void]
    def reset_catalog_memos
      self.applicable_catalogs = nil
      self.applicable_catalog_groups = nil
      self.quantity_rules_resolvers = nil
      self.standing_companies = nil
      self.price_lists = nil
    end

    # Returns the current global pricing context, built from store, currency, country, and market.
    # @return [Spree::Pricing::Context]
    def global_pricing_context
      super || begin
        self.global_pricing_context = Spree::Pricing::Context.new(
          currency: currency,
          store: store,
          country: tax_country,
          market: market,
          channel: channel
        )
      end
    end

    private

    # One key for every buyer-derived memo, so they cannot drift apart.
    #
    # @return [Array]
    def catalog_memo_key(company: nil, user: nil, channel: nil)
      [store&.id, company&.id, normalized_catalog_user(user)&.id, (channel || self.channel)&.id]
    end

    # Normalized before the key is built, not just before the query: the key
    # is an id, so an admin and a customer sharing one would share an entry.
    #
    # @return [Object, nil]
    def normalized_catalog_user(user)
      user if user.is_a?(Spree.customer_class)
    end
  end
end
