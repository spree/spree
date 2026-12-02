module Spree
  module AgentTools
    module Storefront
      # One product in full: its description, price, stock and, on request,
      # its variants, media and options.
      class GetProduct < BaseTool
        tool_name 'get_product'
        title 'Get a product'
        description 'Read one product in full, by id (prod_…) or slug. Expand variants to see each size or colour ' \
                    'with its own price and stock, media for its images, option_types for the choices it offers.'

        param :id, description: 'The product\'s id (prod_…) or slug, as search_products returns it', required: true
        expand_param '["variants", "media", "option_types", "categories"]'
        localized_params

        def call(id:, expand: nil, currency: nil, locale: nil, country: nil)
          fetch('products', :show, query_from(expand: expand, currency: currency, locale: locale, country: country), id: id)
        end
      end
    end
  end
end
