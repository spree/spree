module Spree
  module AgentTools
    module Shopping
      # UCP `search_catalog`, over the storefront's own product search, so an
      # agent sees the merchant's ranking and catalog narrowing rather than
      # a table scan that disagrees with what the storefront shows.
      class SearchCatalog < Tool
        self.capability = :catalog_search

        MAX_LIMIT = 50

        tool_name 'search_catalog'
        title 'Search the catalog'
        description 'Search the store\'s products by the shopper\'s words, categories, price, options such as ' \
                    'color or size, and stock. An empty query ' \
                    'lists the catalog. Each product lists the variants that can be bought, with prices in minor ' \
                    'units, and url, its page on the store. Pass pagination.cursor from the last answer for the next page.'

        catalog_schema 'The search: query, filters, pagination and context.', {
          'query' => { 'type' => 'string', 'description' => 'The shopper\'s words, e.g. "linen shirt".' },
          'filters' => {
            'type' => 'object',
            'properties' => {
              'categories' => { 'type' => 'array', 'items' => { 'type' => 'string' },
                                'description' => 'Category ids (ctg_…), as list_categories returns them and each product\'s categories[].value.' },
              'price' => { 'type' => 'object', 'description' => 'In minor units of the market\'s currency.',
                           'properties' => { 'min' => { 'type' => 'integer' }, 'max' => { 'type' => 'integer' } } },
              # The store's own filters, which UCP lets a business add.
              'options' => { 'type' => 'array', 'items' => { 'type' => 'string' },
                             'description' => 'Option value ids (optval_…), from the option filters get_product_filters ' \
                                              'lists, e.g. a color and a size. A product matches when one of its ' \
                                              'variants has one of the values of each option named.' },
              'in_stock' => { 'type' => 'boolean',
                              'description' => 'true for products that can be bought now: in stock or on backorder.' }
            }
          },
          'pagination' => {
            'type' => 'object',
            'properties' => {
              'cursor' => { 'type' => 'string' },
              'limit' => { 'type' => 'integer', 'description' => "Default #{DEFAULT_LIMIT}, at most #{MAX_LIMIT}." }
            }
          }
        }

        def summary(arguments)
          query = object(object(arguments)&.dig(:catalog))&.dig(:query)
          query.present? ? "Search for #{query}" : 'Browse the catalog'
        end

        protected

        def answer(catalog)
          messages = []
          query = search_query(catalog, messages)
          return query if query.key?(:ucp)

          response = store_api('products', :index, params: query)
          return failure(response) unless response.success?

          page = response.meta.to_h
          # A page past the last one a cursor can reach would be clamped back
          # to this one, so an agent following it would loop.
          next_page = page['next'].to_i.between?(1, MAX_PAGE) ? page['next'] : nil
          {
            ucp: Ucp.envelope(capability),
            products: Array(response.data).map { |product| Ucp.product(product) },
            pagination: { has_next_page: next_page.present?, cursor: next_page&.to_s, total_count: page['count'] }.compact,
            messages: messages.presence
          }.compact
        end

        private

        # @param messages [Array<Hash>] collects what the answer should tell
        #   the agent, such as a filter it left out
        # @return [Hash] the Store API query, or a UCP error
        def search_query(catalog, messages)
          pagination = object(catalog[:pagination]) || {}
          filters = object(catalog[:filters]) || {}
          price = object(filters[:price]) || {}
          q = {
            search: (catalog[:query].to_s.presence if catalog[:query].is_a?(String)),
            in_categories: Array(filters[:categories]).grep(String).presence,
            with_option_value_ids: Array(filters[:options]).grep(String).presence,
            in_stock: (true if filters[:in_stock] == true)
          }

          if price[:min].present? || price[:max].present?
            currency = market_currency(catalog)
            return Ucp.error('unsupported', 'The store sells in no market, so prices cannot be filtered.', capability) unless currency

            # UCP reads the bounds in the context's currency. The market sells
            # in another, and the store does not convert, so the filter is
            # left out and the agent is told why.
            if (asked = requested_currency(catalog)) && asked != currency
              messages << { type: 'info', code: 'filter_not_applied', path: '$.catalog.filters.price',
                            content: "Prices here are in #{currency}, not #{asked}, so the price filter was not applied." }
              return search_params(catalog, pagination, q)
            end

            q[:price_gte] = Ucp.major(price[:min], currency)
            q[:price_lte] = Ucp.major(price[:max], currency)
            return invalid_price if price.slice(:min, :max).compact_blank.size != q.slice(:price_gte, :price_lte).compact.size
          end

          search_params(catalog, pagination, q)
        end

        def search_params(catalog, pagination, ransack)
          localization(catalog).merge(q: ransack.compact.presence, page: page_for(pagination), limit: limit_for(pagination),
                                      expand: PRODUCT_EXPANSIONS).compact
        end

        def invalid_price
          Ucp.error('invalid', 'price.min and price.max are whole numbers in minor units, e.g. 2500 for 25.00.', capability,
                    severity: 'recoverable', path: '$.catalog.filters.price')
        end

        # The cursor is the Store API's next page number.
        def page_for(pagination)
          pagination[:cursor].to_s.match?(/\A\d{1,5}\z/) ? pagination[:cursor].to_i.clamp(1, MAX_PAGE) : 1
        end

        def limit_for(pagination)
          limit = pagination[:limit]
          limit.is_a?(Integer) ? limit.clamp(1, MAX_LIMIT) : DEFAULT_LIMIT
        end
      end
    end
  end
end
