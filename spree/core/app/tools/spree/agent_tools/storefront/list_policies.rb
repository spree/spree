module Spree
  module AgentTools
    module Storefront
      # The store's terms: returns, shipping, privacy.
      class ListPolicies < BaseTool
        tool_name 'list_policies'
        title 'List policies'
        description 'List the store\'s policies, such as returns, shipping, privacy and terms of service. ' \
                    'Call get_policy for one policy\'s full text.'

        param :locale, description: 'Language to answer in, e.g. "de"'

        def call(locale: nil)
          list('policies', query_from(limit: MAX_LIMIT, locale: locale))
        end
      end
    end
  end
end
