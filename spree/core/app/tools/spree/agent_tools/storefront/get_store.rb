module Spree
  module AgentTools
    module Storefront
      # Who the shopper is buying from.
      class GetStore < BaseTool
        tool_name 'get_store'
        title 'Get store details'
        description 'Read the store\'s public details: its name, logo, social accounts, customer support email and ' \
                    'search engine title and description.'

        param :locale, description: 'Language to answer in, e.g. "de"'

        def call(locale: nil)
          fetch('store', :show, query_from(locale: locale))
        end
      end
    end
  end
end
