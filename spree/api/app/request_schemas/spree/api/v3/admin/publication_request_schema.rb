module Spree
  module Api
    module V3
      module Admin
        # One channel of a product's, category's or collection's `publications` set.
        class PublicationRequestSchema < Spree::Api::V3::RequestSchema
          publishes 'PublicationParams'

          attribute :id, :id, description: 'An existing publication, in place of `channel_id`.'
          attribute :channel_id, :id, example: 'ch_abc123', description: 'The channel to publish on. Cannot be changed afterwards.'
          attribute :published_at, :datetime, nullable: true, description: 'When the record goes live on the channel. Null means immediately.'
          attribute :unpublished_at, :datetime, nullable: true, description: 'When the record comes down from the channel. Null means never.'
        end
      end
    end
  end
end
