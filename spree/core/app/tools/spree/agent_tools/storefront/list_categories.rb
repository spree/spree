module Spree
  module AgentTools
    module Storefront
      # The store's category tree, as its storefront shows it.
      class ListCategories < BaseTool
        tool_name 'list_categories'
        title 'List categories'
        description 'List the categories products are organized in. Each tree starts at a root of depth 0, such as ' \
                    '"Clothing", whose children are depth 1. Filter with {"depth_eq": 0} for the roots, ' \
                    '{"parent_id_eq": "ctg_…"} for one category\'s children or {"name_cont": "shoe"} by name. ' \
                    'Pass a category\'s id to search_catalog in filters.categories to browse it.'

        param :filters, type: :object, description: 'Store API filters, e.g. {"depth_eq": 0}'
        param :sort, description: 'A field to sort by, - for descending, e.g. "name"'
        expand_param '["children", "ancestors"]'
        page_params
        param :locale, description: 'Language to answer in, e.g. "de"'

        def call(filters: nil, sort: nil, expand: nil, limit: nil, page: nil, locale: nil)
          list('categories', query_from(q: filters_from(filters).presence, sort: sort, expand: expand, limit: limit, page: page, locale: locale))
        end
      end
    end
  end
end
