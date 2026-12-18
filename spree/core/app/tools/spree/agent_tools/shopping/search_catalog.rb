module Spree
  module AgentTools
    module Shopping
      # UCP `search_catalog`, over the storefront's own product search, so an
      # agent sees the merchant's ranking and catalog narrowing rather than
      # a table scan that disagrees with what the storefront shows.
      class SearchCatalog < Tool
        self.capability = :catalog_search

        DEFAULT_LIMIT = 10
        MAX_LIMIT = 50
        # Far past any catalog an agent pages through, and short of a page
        # number whose offset overflows the database's integer.
        MAX_PAGE = 10_000

        tool_name 'search_catalog'
        title 'Search the catalog'
        description 'Search the store\'s products by the shopper\'s words, categories and price. An empty query ' \
                    'lists the catalog. Each product lists the variants that can be bought, with prices in minor ' \
                    'units, and url, its page on the store. Pass pagination.cursor from the last answer for the next page.'

        catalog_schema 'The search: query, filters, pagination and context.', {
          'query' => { 'type' => 'string', 'description' => 'The shopper\'s words, e.g. "linen shirt".' },
          'filters' => {
            'type' => 'object',
            'properties' => {
              'categories' => { 'type' => 'array', 'items' => { 'type' => 'string' },
                                'description' => 'Category ids (ctg_…), as list_categories returns them.' },
              'price' => { 'type' => 'object', 'description' => 'In minor units of the market\'s currency.',
                           'properties' => { 'min' => { 'type' => 'integer' }, 'max' => { 'type' => 'integer' } } }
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
          query, refusal = search_query(catalog)
          return refusal if refusal

          response = store_api('products', :index, params: query)
          return failure(response) unless response.success?

          page = response.meta.to_h
          {
            ucp: Ucp.envelope(:catalog_search),
            products: Array(response.data).map { |product| Ucp.product(product) },
            pagination: { has_next_page: page['next'].present?, cursor: page['next']&.to_s, total_count: page['count'] }.compact
          }
        end

        private

        # @return [Array(Hash, Hash)] the Store API query, or nil and a refusal
        def search_query(catalog)
          pagination = object(catalog[:pagination]) || {}
          filters = object(catalog[:filters]) || {}
          price = object(filters[:price]) || {}
          q = {
            search: (catalog[:query].to_s.presence if catalog[:query].is_a?(String)),
            in_categories: Array(filters[:categories]).grep(String).presence
          }

          if price[:min].present? || price[:max].present?
            currency = market_currency(catalog)
            return [nil, currency] if currency.is_a?(Hash)

            q[:price_gte] = Ucp.major(price[:min], currency)
            q[:price_lte] = Ucp.major(price[:max], currency)
            return [nil, invalid_price] if price.slice(:min, :max).compact_blank.size != q.slice(:price_gte, :price_lte).compact.size
          end

          [localization(catalog).merge(q: q.compact.presence, page: page_for(pagination), limit: limit_for(pagination),
                                       expand: PRODUCT_EXPANSIONS).compact, nil]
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
