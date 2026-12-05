module Spree
  module AgentTools
    module Storefront
      # Finds products the way a shopper browses: by words, by category or
      # collection, by price, stock or option, in a chosen order.
      class SearchProducts < BaseTool
        # What a list needs to compare products. A full product carries its
        # description twice, as text and HTML, which for ten products is most
        # of a model's context; get_product returns it in full.
        DEFAULT_FIELDS = %w[name slug price original_price thumbnail_url in_stock available purchasable].freeze

        tool_name 'search_products'
        title 'Search products'
        description 'Find products for sale in this store. Pass query for words the shopper used, category_id or ' \
                    'collection_id to browse one, and filters for anything else: price_gte and price_lte for a ' \
                    'price range, in_stock, with_option_value_ids for sizes or colours (get_product_filters names ' \
                    'them), tags_name_cont. Each result is a summary, with storefront_url: the product\'s page on ' \
                    'the storefront, the link to give the shopper. Call get_product for one product in full.'

        param :query, description: 'Words the shopper used, e.g. "linen shirt". Matched against product names and SKUs; ' \
                                   'a search provider may match more'
        param :category_id, description: 'A category to browse, by id (ctg_…) as list_categories returns it'
        param :collection_id, description: 'A collection to browse, by id (coll_…) or permalink as list_collections returns it'
        param :filters, type: :object,
                        description: 'Store API product filters, e.g. {"price_gte": "20", "price_lte": "50", ' \
                                     '"in_stock": true, "with_option_value_ids": ["optval_…"]}'
        param :sort, description: 'price, -price, name, -name, -available_on for newest, best_selling or manual ' \
                                  '(the store\'s own order within a category or collection). Default: manual when ' \
                                  'browsing a category or collection, otherwise the search provider\'s order.'
        param :fields, type: :array, items: :string,
                       description: "Product fields to return (default #{DEFAULT_FIELDS.join(', ')}). " \
                                    'id and storefront_url are always included.'
        expand_param '["variants", "media", "option_types", "categories"]'
        page_params
        localized_params

        def call(query: nil, category_id: nil, collection_id: nil, filters: nil, sort: nil, fields: nil,
                 expand: nil, limit: nil, page: nil, currency: nil, locale: nil, country: nil)
          search = search_filters(filters, search: query, in_category: category_id)
          arguments = query_from(q: search.presence, sort: sort, fields: fields.presence || DEFAULT_FIELDS, expand: expand,
                                 limit: limit, page: page, currency: currency, locale: locale, country: country)

          # A collection lists its products in its own order, so it is read
          # through its own endpoint rather than as a filter.
          result = if collection_id.present?
                     list('collection_products', arguments, collection_id: collection_id)
                   else
                     list('products', arguments)
                   end
          return result if result.key?(:error)

          result.merge(records: with_storefront_urls(result[:records]))
        end
      end
    end
  end
end
