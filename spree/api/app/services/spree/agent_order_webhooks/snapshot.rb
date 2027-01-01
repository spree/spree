# frozen_string_literal: true

module Spree
  module AgentOrderWebhooks
    # What an agent is told about a purchase that began in it: the Store API's
    # own order, or order group, cut down to the fields listed here. It never
    # holds the buyer's name, address, email or phone, and a field added to
    # the order is left out until it is listed.
    #
    # `order()` in packages/mcp/src/store/ucp.ts reads these fields, so one it
    # starts to read is added here too.
    class Snapshot
      ITEM = %w[id variant_id name options_text quantity price total thumbnail_url].freeze
      FULFILLMENT = [
        'id', 'status', 'fulfillment_type', 'tracking', 'tracking_url', 'fulfilled_at', 'delivered_at', { 'items' => %w[item_id quantity] }
      ].freeze
      TOTALS = %w[currency item_total discount_total delivery_total additional_tax_total fee_total total].freeze
      ORDER = [
        *TOTALS, 'fulfillment_status', { 'items' => ITEM, 'fulfillments' => FULFILLMENT, 'manual_discounts' => %w[amount] }
      ].freeze
      GROUP = [*TOTALS, { 'orders' => ORDER }].freeze

      # @param purchase [Spree::Order, Spree::OrderGroup]
      def initialize(purchase)
        @purchase = purchase
      end

      # @return [String, nil] the profile address of the agent the purchase began in
      def agent_profile_url
        orders.first&.agent_profile_url.presence
      end

      # Whether there is an agent to tell, and every order of the purchase is
      # placed. A divided checkout places its orders one after another.
      def reportable?
        agent_profile_url.present? && @purchase.cart_id.present? && orders.all?(&:completed_at?)
      end

      # @return [String] the cart's prefixed id, which opens nothing alone
      def cart_id
        Spree::Cart.prefixed_id_for(@purchase.cart_id)
      end

      # The id the agent holds for the checkout. After a handoff the cart's
      # token is the buyer's, so the prefixed id stands alone.
      def id
        handed_off? ? cart_id : "#{cart_id}.#{@purchase.token}"
      end

      # @return [Hash]
      def order
        fields = group? ? GROUP : ORDER
        # The buyer finished a handed-off purchase alone, so its number is theirs too.
        fields = ['number', *fields] unless handed_off?
        permit(in_purchase_locale { payload }, fields)
      end

      private

      def group?
        @purchase.is_a?(Spree::OrderGroup)
      end

      def orders
        @orders ||= group? ? @purchase.orders.order(:id).to_a : [@purchase]
      end

      def handed_off?
        orders.any?(&:agent_handed_off_at?)
      end

      # An agent sees what a guest does, so a channel that hides its prices from
      # guests hides them here too, whoever signed in to place the order.
      def payload
        hide_prices = orders.first.channel&.storefront_prices_hidden?
        @purchase.event_payload_for("#{@purchase.event_prefix}.updated", hide_prices: hide_prices)
      end

      # Product names in the language the order was placed in. A job otherwise
      # reads them in the locale of whoever made the change, and blank when the
      # store's own language is not the application's.
      def in_purchase_locale(&block)
        store = @purchase.store
        previous_fallbacks = Mobility.store_based_fallbacks
        Spree::Locales::SetFallbackLocaleForStore.new.call(store: store)
        store_locale = store.default_market&.default_locale
        Spree::Current.with_content_locale(store_locale) do
          I18n.with_locale(@purchase.locale.presence || store_locale, &block)
        end
      ensure
        Mobility.store_based_fallbacks = previous_fallbacks
      end

      def permit(record, fields)
        nested = fields.grep(Hash).reduce({}, :merge)
        nested.each_with_object(record.slice(*fields.grep(String))) do |(name, nested_fields), permitted|
          permitted[name] = Array(record[name]).map { |entry| permit(entry, nested_fields) }
        end
      end
    end
  end
end
