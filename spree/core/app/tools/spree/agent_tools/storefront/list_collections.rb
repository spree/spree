module Spree
  module AgentTools
    module Storefront
      # The store's curated groups of products: a sale, new arrivals, a gift
      # guide.
      class ListCollections < BaseTool
        tool_name 'list_collections'
        title 'List collections'
        description 'List the collections the store curates — a sale, new arrivals, a gift guide. Pass a ' \
                    'collection\'s id to search_products to see what it holds.'

        param :filters, type: :object, description: 'Store API filters, e.g. {"permalink_cont": "sale"}'
        page_params
        param :locale, description: 'Language to answer in, e.g. "de"'

        def call(filters: nil, limit: nil, page: nil, locale: nil)
          list('collections', query_from(q: filters_from(filters).presence, limit: limit, page: page, locale: locale))
        end
      end
    end
  end
end
