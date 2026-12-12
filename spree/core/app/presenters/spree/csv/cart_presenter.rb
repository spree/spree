module Spree
  module CSV
    class CartPresenter
      HEADERS = [
        'Cart ID',
        'Status',
        'Email',
        'Name',
        'Customer ID',
        'Accepts Email Marketing',
        'Started At',
        'Last Activity At',
        'Items',
        'Total',
        'Currency'
      ].freeze

      # @param cart [Spree::Cart]
      # @param store [Spree::Store] whose time zone the times are written in
      def initialize(cart, store = cart.store)
        @cart = cart
        @time_zone = Time.find_zone(store.preferred_timezone) || Time.zone
      end

      attr_reader :cart

      def call
        [
          cart.prefixed_id,
          cart.cart_status,
          cart.contact_email,
          cart.contact_name,
          cart.customer&.prefixed_id,
          accepts_marketing? ? I18n.t('spree.say_yes') : I18n.t('spree.say_no'),
          store_time(cart.created_at),
          store_time(cart.updated_at),
          cart.total_quantity,
          Spree::Money::Rounding.format(cart.total, cart.currency),
          cart.currency
        ]
      end

      private

      # What the buyer said at checkout, or the signed-in customer's standing
      # choice when the cart has not asked yet.
      def accepts_marketing?
        cart.accept_marketing.nil? ? cart.customer&.accepts_email_marketing : cart.accept_marketing
      end

      def store_time(time)
        time&.in_time_zone(@time_zone)&.strftime('%Y-%m-%d %H:%M:%S')
      end
    end
  end
end
