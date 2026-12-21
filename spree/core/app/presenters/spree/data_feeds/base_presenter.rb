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

      # Stock counts only where the market can be shipped from, as the
      # store's inventory provider reports it.
      def quantifier_for(variant)
        levels = inventory_provider.stock_levels_for(variant).select { |level| shipping_location_ids.include?(level.stock_location_id) }
        Spree::Stock::Quantifier.new(variant, stock_levels: levels)
      end

      def inventory_provider
        @inventory_provider ||= store.inventory_provider_instance
      end

      def shipping_location_ids
        @shipping_location_ids ||= market.stock_locations_shipping_here(channel).map(&:id)
      end
    end
  end
end
