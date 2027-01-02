module Spree
  module Api
    module V3
      module Admin
        # A registered product feed type. A plain hash from
        # {Spree::DataFeed.types_listing}, so no id.
        class DataFeedTypeSerializer
          include Alba::Resource
          include Typelizer::DSL

          typelize type: [:string, comment: 'The value to send as `type`, e.g. google'],
                   label: :string,
                   description: [:string, nullable: true, comment: 'One line on what the feed is for'],
                   logo_url: [:string, nullable: true, comment: 'An absolute URL or a `data:` URI'],
                   single_market: [:boolean, comment: 'Whether a feed of this type covers one market, set with `market_id`, instead of all of them']

          attributes :type, :label, :description, :logo_url, :single_market
        end
      end
    end
  end
end
