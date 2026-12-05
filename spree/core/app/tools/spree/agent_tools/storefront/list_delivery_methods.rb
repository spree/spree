module Spree
  module AgentTools
    module Storefront
      # How an order from this store can reach the shopper.
      class ListDeliveryMethods < BaseTool
        FULFILLMENT_TYPES = %w[shipping pickup pickup_point digital].freeze

        tool_name 'list_delivery_methods'
        title 'List delivery methods'
        description 'List how orders can be delivered: shipping services, in-store pickup, pickup points and ' \
                    'digital delivery. What a given order costs to deliver is decided at checkout.'

        param :fulfillment_type, description: "Only one kind: #{FULFILLMENT_TYPES.join(', ')}"
        page_params default_limit: MAX_LIMIT
        param :locale, description: 'Language to answer in, e.g. "de"'

        def call(fulfillment_type: nil, limit: nil, page: nil, locale: nil)
          list('delivery_methods', query_from(fulfillment_type: fulfillment_type, limit: limit.presence || MAX_LIMIT, page: page,
                                              locale: locale))
        end
      end
    end
  end
end
