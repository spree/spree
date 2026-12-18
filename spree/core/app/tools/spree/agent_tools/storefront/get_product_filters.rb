module Spree
  module AgentTools
    module Storefront
      # The facets a search can be narrowed by, with how many products each
      # one matches.
      class GetProductFilters < BaseTool
        tool_name 'get_product_filters'
        title 'Get product filters'
        description 'List what a product search can be narrowed by — the price range, availability, options such as ' \
                    'size or colour with their value ids, and a category\'s subcategories when category_id is given — ' \
                    'with how many products each matches, ' \
                    'plus the sort orders on offer. Pass the same query, category and filters as the search.'

        param :query, description: 'Words the shopper searched for'
        param :category_id, description: 'A category, by id (ctg_…) or permalink'
        param :collection_id, description: 'A collection, by id (coll_…) or permalink'
        param :filters, type: :object, description: 'Store API filters already applied, e.g. {"price_gte": "20"}'
        localized_params

        def call(query: nil, category_id: nil, collection_id: nil, filters: nil, currency: nil, locale: nil, country: nil)
          search = search_filters(filters, search: query)
          fetch('product_filters', :index, query_from(q: search.presence, category_id: category_id, collection_id: collection_id,
                                                      currency: currency, locale: locale, country: country))
        end
      end
    end
  end
end
