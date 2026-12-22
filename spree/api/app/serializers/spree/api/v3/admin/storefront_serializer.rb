module Spree
  module Api
    module V3
      module Admin
        # The store's storefront and how it is doing ({Spree::Api::Storefront}).
        class StorefrontSerializer
          include Alba::Resource
          include Typelizer::DSL

          typelize storefront_url: [:string, nullable: true, comment: 'The address customers shop at'],
                   status: [:string, enum: Spree::Api::Storefront::STATUSES,
                                     comment: 'Whether the storefront is connected and clears its cache when the catalog changes'],
                   checked_at: [:string, nullable: true, comment: 'When the storefront last answered, or failed to'],
                   webhook_endpoint_id: [:string, nullable: true, comment: 'The webhook endpoint behind storefront sync. Changes with its key.'],
                   sync_error: [:string, nullable: true, comment: 'Why storefront sync could not be turned on. Only in the answer to an update.'],
                   secret_key: [:string, nullable: true,
                                         comment: "The storefront's `SPREE_WEBHOOK_SECRET`. Only in the answer that creates or renews it."]

          attributes :storefront_url, :status, :secret_key, checked_at: :iso8601

          attribute(:webhook_endpoint_id) { |storefront| storefront.endpoint&.prefixed_id }
          attribute(:sync_error) { params[:sync_error] }
        end
      end
    end
  end
end
