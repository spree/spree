module Spree
  module Api
    module V3
      module Admin
        # Admin API for outbound webhook endpoints — CRUD plus the three
        # endpoint-scoped actions the legacy admin had (send_test, enable,
        # disable).
        class WebhookEndpointsController < ResourceController
          scoped_resource :webhooks

          request_params :webhook_endpoint do |body|
            body.attribute :name, :string,
              nullable: true,
              example: 'Order pipeline',
              description: 'A label shown in the dashboard list.'
            body.attribute :url, :string,
              required: true, on: :create,
              example: 'https://example.com/webhooks/orders',
              description: 'HTTPS destination URL. It cannot resolve to a private IP address outside development.'
            body.attribute :active, :boolean,
              description: 'Defaults to true on create. Prefer the disable and enable endpoints to pause one.'
            body.attribute :subscriptions, :array, of: :string,
                                                   example: %w[order.placed order.canceled],
                                                   description: 'Event names this endpoint receives. An empty list or `["*"]` subscribes ' \
                                                                'to every event; otherwise list exact names (`order.completed`) or patterns ' \
                                                                'with `*` in place of a segment (`order.*`, `*.created`). At most 200 entries ' \
                                                                'of up to 100 characters. The caller needs the read permission for every ' \
                                                                'subject the list reaches (`read_orders` for `order.*`), so `*` needs all of them.'
          end

          request_params 'WebhookEndpointDisableParams', action: :disable do |body|
            body.attribute :reason, :string,
              example: 'Investigating elevated 5xx rate',
              description: 'Shown next to the disabled indicator. Defaults to "Manually disabled".'
          end

          # The check reads what the save does not write (a URL change keeps
          # the stored subscriptions), so the row stays locked from check to
          # save: another caller's subscription change cannot land in between.
          around_action :lock_endpoint, only: :update
          before_action :reject_unauthorized_subscription!, only: [:create, :update]

          # POST /api/v3/admin/webhook_endpoints/:id/send_test
          #
          # Fires a synthetic `webhook.test` delivery so admins can verify the
          # endpoint is reachable + their signature-verification code works.
          #
          # @return [Hash] the serialized {Spree::WebhookDelivery}, HTTP 201.
          def send_test
            @resource = find_resource
            authorize!(:update, @resource)

            delivery = @resource.send_test!
            render json: Spree.api.admin_webhook_delivery_serializer.new(delivery).to_h, status: :created
          end

          # PATCH /api/v3/admin/webhook_endpoints/:id/enable
          #
          # Re-enables an endpoint that was auto-disabled after repeated failures.
          #
          # @return [Hash] the serialized {Spree::WebhookEndpoint}.
          def enable
            @resource = find_resource
            authorize!(:update, @resource)

            @resource.enable!
            render json: serialize_resource(@resource)
          end

          # PATCH /api/v3/admin/webhook_endpoints/:id/disable
          #
          # Manual disable — separate from the auto-disable threshold so the
          # caller can pause an endpoint without waiting for failures.
          #
          # @param reason [String] optional human-readable reason; defaults to
          #   `"Manually disabled"` when blank.
          # @return [Hash] the serialized {Spree::WebhookEndpoint}.
          def disable
            @resource = find_resource
            authorize!(:update, @resource)

            @resource.disable!(reason: params[:reason].presence || 'Manually disabled', notify: false)
            render json: serialize_resource(@resource)
          end

          protected

          def model_class
            Spree::WebhookEndpoint
          end

          def serializer_class
            Spree.api.admin_webhook_endpoint_serializer
          end

          def scope
            current_store.webhook_endpoints.accessible_by(current_ability, :show)
          end

          def permitted_params
            params.permit(*permitted_attributes)
          end

          private

          # An endpoint receives the full record each event is about, so the
          # webhooks permission alone cannot route events to a URL: the caller
          # must also be able to read what they subscribe to, and hold the
          # permission a credential event names. Checked whenever the
          # subscriptions or the destination change, against what the endpoint
          # would receive afterwards, and on a new URL against the deliveries
          # still queued for it.
          def reject_unauthorized_subscription!
            return unless action_name == 'create' || permitted_params.key?(:url) || permitted_params.key?(:subscriptions)

            required = Spree::WebhookEndpoint.permissions_to_receive(resulting_subscriptions)
            required |= @resource.permissions_to_repoint if repointing?
            missing = required.reject { |key| holds_permission?(key) }
            return if missing.empty?

            render_error(
              code: Spree::Api::V3::ErrorHandler::ERROR_CODES[:access_denied],
              message: "Receiving these events requires the #{missing.to_sentence} permission",
              status: :forbidden,
              details: { required_permissions: missing }
            )
          end

          def lock_endpoint(&)
            @resource.with_lock(&)
          end

          def repointing?
            action_name == 'update' && permitted_params.key?(:url) && permitted_params[:url] != @resource.url
          end

          def resulting_subscriptions
            return permitted_params[:subscriptions].to_a if permitted_params.key?(:subscriptions)
            return [] if action_name == 'create'

            @resource.subscriptions
          end
        end
      end
    end
  end
end
