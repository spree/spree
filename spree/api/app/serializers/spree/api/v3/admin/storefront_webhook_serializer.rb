module Spree
  module Api
    module V3
      module Admin
        # Serializes {Spree::StorefrontWebhook}: whether the store's storefront
        # receives webhooks, and the endpoint that delivers them. A value
        # object, so no id.
        class StorefrontWebhookSerializer
          include Alba::Resource
          include Typelizer::DSL

          typelize url: [:string, nullable: true, comment: 'Where the storefront receives webhooks; null while the store has no storefront URL.'],
                   status: [:string, enum: Spree::StorefrontWebhook::STATUSES, enum_type_name: 'StorefrontWebhookStatus'],
                   subscriptions: [:string, multi: true],
                   endpoint: ['WebhookEndpoint', nullable: true, comment: 'The connected endpoint, or else the outdated one.']

          attributes :url, :status, :subscriptions

          one :endpoint, resource: proc { Spree.api.admin_webhook_endpoint_serializer }
        end
      end
    end
  end
end
