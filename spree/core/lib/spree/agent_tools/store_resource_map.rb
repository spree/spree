module Spree
  module AgentTools
    # What the storefront agent tools may reach in the Store API.
    #
    # Written out by hand rather than derived like {ResourceMap}. Admin
    # controllers declare a permission scope, which is what that map is built
    # from; Store controllers declare none, because the publishable key, the
    # cart token and the signed-in customer gate them. The Store API is also
    # small enough to list and too sensitive to infer: a Store controller that
    # gains an action is reachable by every agent holding a public key.
    #
    # Every Store API route is accounted for, either here or in {EXCLUDED}
    # with the reason it is not offered. The contract spec in `spree_api`
    # fails on a route that is neither, so a new Store endpoint is a decision,
    # not an accident.
    #
    # See docs/plans/6.2-store-mcp-and-ucp.md.
    module StoreResourceMap
      # One resource an agent can read, and the Store API paths that serve it.
      Entry = Struct.new(:key, :controller, :paths, keyword_init: true) do
        # The operation's path with its segments filled, each one
        # percent-encoded so an id cannot reach a different route. Dots are
        # encoded too, which `url_encode` leaves alone, so `..` stays one
        # segment rather than a step up the path.
        #
        # @param action [Symbol]
        # @param segments [Hash{Symbol => String}] `id:`, `collection_id:`…
        # @return [String, nil] nil when a segment was not given, or was not
        #   a string or a number
        def path_for(action, **segments)
          path = paths[action.to_sym]
          return if path.nil?

          filled = path.gsub(/:([a-z_]+)/) do
            value = segments[Regexp.last_match(1).to_sym]
            next Regexp.last_match(0) unless value.is_a?(String) || value.is_a?(Integer)
            next Regexp.last_match(0) if value.to_s.strip.empty?

            ERB::Util.url_encode(value.to_s).gsub('.', '%2E')
          end
          filled unless filled.include?(':')
        end
      end

      # Keyed by resource. `controller` is the route's controller, relative to
      # `spree/api/v3/store`; `paths` maps each action to its full path.
      ENTRIES = [
        { key: 'products', controller: 'products',
          paths: { index: '/api/v3/store/products', show: '/api/v3/store/products/:id' } },
        { key: 'product_filters', controller: 'products/filters',
          paths: { index: '/api/v3/store/products/filters' } },
        { key: 'categories', controller: 'categories',
          paths: { index: '/api/v3/store/categories', show: '/api/v3/store/categories/:id' } },
        { key: 'collections', controller: 'collections',
          paths: { index: '/api/v3/store/collections', show: '/api/v3/store/collections/:id' } },
        { key: 'store', controller: 'store', paths: { show: '/api/v3/store/store' } },
        { key: 'policies', controller: 'policies',
          paths: { index: '/api/v3/store/policies', show: '/api/v3/store/policies/:id' } },
        { key: 'markets', controller: 'markets',
          paths: { index: '/api/v3/store/markets', resolve: '/api/v3/store/markets/resolve' } },
        { key: 'delivery_methods', controller: 'delivery_methods', paths: { index: '/api/v3/store/delivery_methods' } }
      ].map { |attributes| Entry.new(**attributes).freeze }.freeze

      LATER_SLICE = 'Needs a cart token or a signed-in customer, which the store MCP server does not take yet ' \
                    '(docs/plans/6.2-store-mcp-and-ucp.md, migration steps 2 and 6).'.freeze
      MARKETS_COVER = 'list_markets answers this: each market names its countries, currency and languages.'.freeze

      # Store API routes no tool reaches, by controller (`carts`) or by one
      # action of a controller (`markets#resolve`), with the reason.
      EXCLUDED = {
        'mcp' => 'The store MCP endpoint itself.',
        'ucp_profiles' => 'The profile that tells an agent where this endpoint is, read before it connects.',
        'collections/products' => 'UCP search filters by category, not collection; list_collections describes them.',
        'auth' => LATER_SLICE,
        'carts' => LATER_SLICE,
        'carts/addresses' => LATER_SLICE,
        'carts/items' => LATER_SLICE,
        'carts/discount_codes' => LATER_SLICE,
        'carts/gift_cards' => LATER_SLICE,
        'carts/fulfillments' => LATER_SLICE,
        'carts/payments' => LATER_SLICE,
        'carts/payment_sessions' => LATER_SLICE,
        'carts/store_credits' => LATER_SLICE,
        'carts/tax_identifiers' => LATER_SLICE,
        'carts/po_documents' => LATER_SLICE,
        'carts/tokens' => 'Replacing the token hands the cart to the shopper, from the checkout link; an agent never does it.',
        'orders' => LATER_SLICE,
        'orders/returns' => LATER_SLICE,
        'orders/claims' => LATER_SLICE,
        'orders/tax_identifiers' => LATER_SLICE,
        'orders/invoices' => LATER_SLICE,
        'orders/invoice_requests' => LATER_SLICE,
        'orders/documents' => LATER_SLICE,
        'customers' => LATER_SLICE,
        'customer/orders' => LATER_SLICE,
        'customer/addresses' => LATER_SLICE,
        'customer/credit_cards' => LATER_SLICE,
        'customer/gift_cards' => LATER_SLICE,
        'customer/store_credits' => LATER_SLICE,
        'customer/tax_identifiers' => LATER_SLICE,
        'customer/digital_links' => LATER_SLICE,
        'customer/data_requests' => LATER_SLICE,
        'customer/payment_setup_sessions' => LATER_SLICE,
        'customer/password_resets' => 'Account recovery runs from an emailed link, for the person, not an agent.',
        'wishlists' => LATER_SLICE,
        'wishlist_items' => LATER_SLICE,
        'account/companies' => LATER_SLICE,
        'companies' => LATER_SLICE,
        'companies/addresses' => LATER_SLICE,
        'companies/members' => LATER_SLICE,
        'companies/invitations' => LATER_SLICE,
        'companies/orders' => LATER_SLICE,
        'company_invitations' => 'Addressed by an emailed invitation token, which is a credential.',
        'digital_links' => 'Addressed by a download token, which is a credential.',
        'data_requests' => 'Addressed by an emailed confirmation token, which is a credential.',
        'data_request_downloads' => 'Addressed by an emailed download token, which is a credential.',
        'data_request_confirmations' => 'Addressed by an emailed confirmation token, which is a credential.',
        'newsletter_subscribers' => 'Subscribing a person is their own decision, made on the storefront.',
        'data_feeds' => 'Whole-catalog feeds for shopping platforms; search_catalog serves an agent better.',
        'custom_field_definitions' => 'Fields a shopper fills in at checkout or in an account, which come later.',
        'channel' => 'Describes how the storefront is configured, not anything a shopper asks about.',
        'sellers' => 'Seller profiles come with a marketplace slice; a product already names its seller.',
        'countries' => MARKETS_COVER,
        'currencies' => MARKETS_COVER,
        'locales' => MARKETS_COVER,
        'markets/countries' => MARKETS_COVER,
        'markets#show' => 'list_markets returns every market in full.',
        'delivery_methods#show' => 'list_delivery_methods returns every delivery method in full.',
        'delivery_methods#pickup_locations' => 'Pickup is chosen for a cart at checkout, which comes later.',
        'delivery_methods#pickup_points' => 'Pickup is chosen for a cart at checkout, which comes later.'
      }.freeze

      class << self
        # @return [Array<Entry>]
        def all
          ENTRIES
        end

        # @param key [String, Symbol]
        # @return [Entry]
        # @raise [KeyError] for a resource the map does not hold — a tool
        #   names its resource in code, so a miss is a bug, not input
        def fetch(key)
          ENTRIES.find { |entry| entry.key == key.to_s } || raise(KeyError, "No store resource #{key.inspect}")
        end
      end
    end
  end
end
