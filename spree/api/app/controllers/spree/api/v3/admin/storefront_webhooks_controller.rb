module Spree
  module Api
    module V3
      module Admin
        # The webhook endpoint that keeps the store's Next.js storefront in
        # sync ({Spree::StorefrontWebhook}). Connecting it creates an endpoint
        # at the storefront's webhook path, subscribed to the events it
        # refreshes its caches on, and reveals its secret once.
        class StorefrontWebhooksController < Admin::BaseController
          include Spree::Api::V3::Admin::Concerns::WebhookReceivePermissions

          scoped_resource :webhooks

          # GET /api/v3/admin/store/storefront_webhook
          def show
            authorize!(:show, Spree::WebhookEndpoint)

            render json: serialize(storefront_webhook)
          end

          # POST /api/v3/admin/store/storefront_webhook
          #
          # Creates the endpoint, replacing one at an old storefront URL.
          def create
            authorize!(:create, Spree::WebhookEndpoint)
            authorize!(:destroy, storefront_webhook.outdated_endpoint) if storefront_webhook.status == 'outdated'
            return if reject_missing_receive_permissions(Spree::WebhookEndpoint.permissions_to_receive(storefront_webhook.subscriptions))

            if storefront_webhook.connect
              render json: serialize(storefront_webhook), status: :created
            else
              render_validation_error(storefront_webhook.errors)
            end
          end

          # PATCH /api/v3/admin/store/storefront_webhook
          #
          # Points the endpoint at an old storefront URL to the current one, or
          # subscribes the endpoint at the storefront URL to the events it
          # misses, keeping its secret.
          def update
            endpoint = storefront_webhook.endpoint if %w[outdated incomplete].include?(storefront_webhook.status)
            return update_endpoint unless endpoint

            authorize!(:update, endpoint)
            # Locked from the check to the save, as in WebhookEndpointsController:
            # a subscription change landing in between would reach the URL unchecked.
            endpoint.with_lock do
              required = Spree::WebhookEndpoint.permissions_to_receive(storefront_webhook.subscriptions)
              required |= endpoint.permissions_to_repoint if storefront_webhook.status == 'outdated'
              update_endpoint unless reject_missing_receive_permissions(required)
            end
          end

          private

          def update_endpoint
            if storefront_webhook.update_endpoint
              render json: serialize(storefront_webhook)
            else
              render_validation_error(storefront_webhook.errors)
            end
          end

          def storefront_webhook
            @storefront_webhook ||= Spree::StorefrontWebhook.new(current_store)
          end

          def serialize(storefront_webhook)
            Spree.api.admin_storefront_webhook_serializer.new(storefront_webhook, params: serializer_params).to_h
          end
        end
      end
    end
  end
end
