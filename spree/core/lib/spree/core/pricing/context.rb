module Spree
  module Pricing
    class Context
      attr_reader :variant, :currency, :store, :country, :market, :channel, :user, :quantity, :date, :order, :company

      # Initializes the context
      # @param variant [Spree::Variant]
      # @param currency [String]
      # @param store [Spree::Store]
      # @param country [Spree::Country] where the buyer is taxed
      # @param market [Spree::Market]
      # @param channel [Spree::Channel]
      # @param user [Spree::User]
      # @param quantity [Integer]
      # @param date [Time]
      # @param order [Spree::Order]
      # @param company [Spree::Company] the purchase node — catalog-attached
      #   price lists resolve through it, nearest node first
      def initialize(variant: nil, currency:, store: nil, country: nil, market: nil, channel: nil, user: nil, quantity: nil, date: nil, order: nil, company: nil)
        @variant = variant
        @currency = currency
        @store = store || Spree::Current.store
        @country = country || Spree::Current.tax_country
        @market = market || Spree::Current.market
        @channel = channel || Spree::Current.channel
        @user = user
        @quantity = quantity
        @date = date || Time.current
        @order = order
        @company = company
      end

      # The same question asked for a line of another size.
      #
      # @param quantity [Integer, nil] nil for no particular size
      # @return [Spree::Pricing::Context]
      def with_quantity(quantity)
        dup.tap { |context| context.quantity = quantity }
      end

      # The destination as a code. Rules compare against this rather than the
      # country row, so eligibility keeps working once Spree::Country is gone.
      #
      # @return [String, nil]
      def country_code
        country&.iso
      end

      # Returns a new context from a variant and currency
      # @param variant [Spree::Variant]
      # @param currency [String]
      # @return [Spree::Pricing::Context]
      def self.from_currency(variant, currency)
        new(variant: variant, currency: currency)
      end

      # The owner's own market, not Spree::Current's: a cart carries the market it
      # was placed on, and pricing a line from the request context instead makes
      # the same cart price differently between two requests depending on whether
      # the client sent a country hint. Catalogue requests have no owner and keep
      # the Spree::Current fallback.
      def self.from_order(variant, order, quantity: nil)
        new(
          variant: variant,
          currency: order.currency,
          store: order.store,
          country: order.tax_country,
          market: order.market,
          channel: order.channel,
          user: order.customer,
          quantity: quantity || order.line_items.find_by(variant: variant)&.quantity,
          order: order,
          company: order.resolved_company
        )
      end

      # Returns the cache key for the context
      # @return [String]
      def cache_key
        [
          'spree',
          'pricing',
          variant.id,
          currency,
          store&.id,
          # Countries are reference data with no id; the ISO code is the identity.
          country&.iso,
          market&.id,
          channel&.id,
          user&.id,
          company&.id,
          quantity,
          date&.to_i
        ].compact.join('/')
      end

      protected

      attr_writer :quantity
    end
  end
end
