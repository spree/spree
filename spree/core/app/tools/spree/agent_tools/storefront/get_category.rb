module Spree
  module AgentTools
    module Storefront
      # One category: its description and where it sits in the tree.
      class GetCategory < BaseTool
        tool_name 'get_category'
        title 'Get a category'
        description 'Read one category by id (ctg_…) or permalink (e.g. "clothing/shirts"), with its description. ' \
                    'Expand children or ancestors to move through the tree.'

        param :id, description: 'The category\'s id (ctg_…) or permalink', required: true
        expand_param '["children", "ancestors"]'
        param :locale, description: 'Language to answer in, e.g. "de"'

        def call(id:, expand: nil, locale: nil)
          fetch('categories', :show, query_from(expand: expand, locale: locale), id: id)
        end
      end
    end
  end
end
