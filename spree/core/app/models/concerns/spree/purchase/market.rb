module Spree
  module Purchase
    module Market
      extend ActiveSupport::Concern

      # The including model declares `belongs_to :market` itself: an order
      # reads a deleted market back, a cart does not.
      included do
        attr_accessor :skip_market_resolution

        before_validation :ensure_market_presence
        before_validation :resolve_market_from_currency, if: -> { persisted? && currency_changed? && !skip_market_resolution }
      end

      def ensure_market_presence
        self.market ||= Spree::Current.market || store&.default_market
      end

      # When currency changes, auto-resolve the matching market (mirrors Order).
      def resolve_market_from_currency
        return unless store&.markets&.exists?
        return if market&.currency == currency

        resolved = store.markets.find_by(currency: currency)
        self.market = resolved if resolved
      end

      # Whether the purchase's market sells to the address's country. With no
      # market, or no country to compare, there is nothing to hold it to.
      #
      # @param address [Spree::Address, nil]
      # @return [Boolean]
      def market_serves_address?(address)
        return true if market.nil? || address&.country_code.blank?

        market.market_countries.any? { |market_country| market_country.country_code == address.country_code }
      end

      # What the purchase is told when its ship address is outside its market.
      # A code the country list does not know stands in for the missing name.
      #
      # @return [String]
      def ship_address_outside_market_message
        I18n.t('spree.checkout_requirements.ship_address_outside_market',
               country: ship_address.country_name || ship_address.country_code)
      end
    end
  end
end
