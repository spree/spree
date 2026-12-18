module Spree
  module AgentTools
    module Storefront
      # Where the store sells, and in which currency and languages.
      class ListMarkets < BaseTool
        tool_name 'list_markets'
        title 'List markets'
        description 'List the markets the store sells in. Each names its countries, its currency and its ' \
                    'languages, which are the values the other tools accept as country, currency and locale.'

        param :locale, description: 'Language to answer in, e.g. "de"'

        def call(locale: nil)
          list('markets', query_from(locale: locale))
        end
      end
    end
  end
end
