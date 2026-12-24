module Spree
  module DataFeeds
    # Builds one feed file: what a guest of the channel can buy in the
    # market, in one language. The caller sets Spree::Current for the market
    # and language, as a request would.
    class BasePresenter
      # The context defaults to the store's default market in its default
      # language, for a presenter written before 6.2 that passes the feed alone.
      #
      # @param data_feed [Spree::DataFeed]
      # @param channel [Spree::Channel] the store's default channel
      # @param market [Spree::Market]
      # @param locale [String] a language the market supports
      # @param origin [String] the storefront URL setting, which product links start with
      def initialize(data_feed, channel: nil, market: nil, locale: nil, origin: nil)
        @data_feed = data_feed
        @store = data_feed.store
        @channel = channel || store.default_channel
        @market = market || store.default_market
        @locale = locale || @market&.default_locale
        @origin = origin || store.preferred_storefront_url.presence
        @item_count = 0
      end

      attr_reader :data_feed, :store, :channel, :market, :locale, :origin

      # @return [Integer] the items written by the last #call
      attr_reader :item_count

      # @return [String] the feed content (XML, CSV, etc.)
      def call
        raise NotImplementedError
      end

      private

      def currency
        market.currency
      end

      def products
        Spree.products_for_context_service.call(
          store: store, channel: channel, market: market,
          base: store.products.for_channel(channel).available(Time.current, currency, include_preorderable: true)
        ).value
      end

      # What a guest pays: base prices, and the price lists that apply to
      # anyone in the market on the channel.
      #
      # @return [Spree::Price, nil]
      def price_for(variant)
        variant.price_for(currency: currency, store: store, market: market, channel: channel, country: market.default_country)
      end

      def product_url(product)
        product.storefront_url(origin, market: market, locale: locale)
      end

      # Stock counts only where the market can be shipped from under the
      # variant's delivery profile, as the store's inventory provider reports it.
      def quantifier_for(variant, product = variant.product)
        location_ids = shipping_location_ids(variant, product)
        levels = inventory_provider.stock_levels_for(variant).select { |level| location_ids.include?(level.stock_location_id) }
        Spree::Stock::Quantifier.new(variant, stock_levels: levels)
      end

      # Whether the variant's seller is selling today and a location that stocks
      # the variant can deliver it to the market. The quantity alone does not
      # say: a variant that is not tracked, or is a pre-order, counts as
      # supplied anywhere, but checkout packs it only where it has a stock level.
      def sold_in_market?(variant, product = variant.product)
        seller = variant.resolved_seller
        return false unless seller.nil? || seller.sellable?

        location_ids = shipping_location_ids(variant, product)
        variant.stock_levels.any? { |level| location_ids.include?(level.stock_location_id) }
      end

      def inventory_provider
        @inventory_provider ||= store.inventory_provider_instance
      end

      # A variant on a marketplace's own product may ship by its seller's
      # profile (see Spree::Variant#resolved_delivery_profile).
      def shipping_location_ids(variant, product)
        profile_id = (variant.delivery_profile_id if product.seller_id.nil?) || product.delivery_profile_id || default_delivery_profile_id
        @shipping_location_ids ||= {}
        @shipping_location_ids[profile_id] ||= market.stock_locations_shipping_here(channel, delivery_profile_id: profile_id).map(&:id)
      end

      def default_delivery_profile_id
        return @default_delivery_profile_id if defined?(@default_delivery_profile_id)

        @default_delivery_profile_id = store.default_delivery_profile&.id
      end

      # A product scheduled to launch later on the channel sells only its
      # pre-order variants until then.
      def launched?(product)
        published_at = product.publication_for(channel)&.published_at
        published_at.nil? || published_at <= Time.current
      end
    end
  end
end
