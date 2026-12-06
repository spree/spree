module Spree
  module AgentTools
    module Storefront
      # One collection and its description.
      class GetCollection < BaseTool
        tool_name 'get_collection'
        title 'Get a collection'
        description 'Read one collection by id (coll_…) or permalink, with its description. Its products come from ' \
                    'search_products with collection_id.'

        param :id, description: 'The collection\'s id (coll_…) or permalink', required: true
        param :locale, description: 'Language to answer in, e.g. "de"'

        def call(id:, locale: nil)
          fetch('collections', :show, query_from(locale: locale), id: id)
        end
      end
    end
  end
end
