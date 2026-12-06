module Spree
  module AgentTools
    module Storefront
      # One policy's full text, for a shopper's question about returns or
      # delivery.
      class GetPolicy < BaseTool
        tool_name 'get_policy'
        title 'Get a policy'
        description 'Read one policy in full, by id (pol_…) or slug (e.g. "return-policy"). Quote it rather than ' \
                    'paraphrasing when a shopper asks what the store allows.'

        param :id, description: 'The policy\'s id (pol_…) or slug, as list_policies returns it', required: true
        param :locale, description: 'Language to answer in, e.g. "de"'

        def call(id:, locale: nil)
          fetch('policies', :show, query_from(locale: locale), id: id)
        end
      end
    end
  end
end
