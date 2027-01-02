module Spree
  module Api
    module V3
      module Admin
        class DataFeedSerializer < V3::BaseSerializer
          typelize type: [:string, comment: 'Feed type. Built-in: google, openai.'],
                   name: :string,
                   slug: :string,
                   active: :boolean,
                   market_id: [:string, nullable: true,
                                        comment: 'The market an `openai` feed covers. Null for a `google` feed, which covers every market.']

          prefixed_id_attributes :market

          attribute :type do |data_feed|
            Spree::DataFeed.api_type_for(data_feed.type)
          end

          attributes :name, :slug, :active, created_at: :iso8601, updated_at: :iso8601

          many :files,
               resource: proc { Spree.api.admin_data_feed_file_serializer },
               if: proc { expand?('files') }
        end
      end
    end
  end
end
