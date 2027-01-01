# frozen_string_literal: true

module Spree
  module Api
    module V3
      module Admin
        # Admin API serializer for {Spree::WebhookDelivery}.
        #
        # Surface the delivery log so admins can audit + retry failed webhook
        # attempts. Includes the request payload + response body so they can
        # inspect what was sent and what the endpoint returned.
        class WebhookDeliverySerializer < V3::BaseSerializer
          typelize event_name: :string,
                   event_id: [:string, nullable: true],
                   response_code: [:number, nullable: true],
                   execution_time: [:number, nullable: true],
                   error_type: [:string, nullable: true],
                   request_errors: [:string, nullable: true],
                   response_body: [:string, nullable: true],
                   success: [:boolean, nullable: true],
                   delivered_at: [:string, nullable: true],
                   payload: ['Record<string, unknown>', nullable: true],
                   webhook_endpoint_id: :string,
                   webhook_endpoint_url: :string

          attributes :event_name, :event_id, :response_code, :execution_time,
                     :error_type, :request_errors

          # An endpoint may have repeated a credential that an old delivery still
          # holds in its payload.
          attribute :response_body do |delivery|
            next if delivery.response_body.nil?

            Spree::WebhookPayloadRedaction.scrub(delivery.response_body, Spree::WebhookPayloadRedaction.split(delivery.payload).last)
          end

          attributes :success,
                     created_at: :iso8601, updated_at: :iso8601,
                     delivered_at: :iso8601

          # Redacted again on read: deliveries written before payload redaction
          # shipped still hold live credentials in the column. Null when the
          # caller cannot read the record the event is about.
          attribute :payload do |delivery|
            # Fails closed: a reader that passes no gate gets nothing. The
            # payload keeps the record body by design, so a caller holding
            # `read_webhooks` alone must not see customer or payment data.
            visible = params[:payload_visible]
            next nil unless visible&.call(delivery)

            Spree::WebhookPayloadRedaction.split(delivery.payload).first
          end

          prefixed_id_attributes :webhook_endpoint

          # Delegated from the parent endpoint — saves callers from having to
          # join the endpoint payload to show "where did this delivery go?".
          attribute :webhook_endpoint_url do |delivery|
            delivery.webhook_endpoint&.url
          end
        end
      end
    end
  end
end
