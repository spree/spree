module Spree
  module Api
    module V3
      module Admin
        # An endpoint receives the full record each event is about, so the
        # webhooks permission alone cannot route events to a URL: the caller
        # must also be able to read what the endpoint receives, and hold the
        # permission a credential event names.
        module WebhookSubscriptionGuard
          private

          # @param subscriptions [Array<String>] what the endpoint would receive afterwards
          # @param repointing [Spree::WebhookEndpoint, nil] the endpoint getting a new URL, whose
          #   deliveries still queued go there too
          # @return [Array<String>] the permissions the caller lacks for it
          def missing_event_permissions(subscriptions, repointing: nil)
            required = Spree::WebhookEndpoint.permissions_to_receive(subscriptions)
            required |= repointing.permissions_to_repoint if repointing
            required.reject { |key| holds_permission?(key) }
          end

          def missing_event_permissions_message(missing)
            "Receiving these events requires the #{missing.to_sentence} permission"
          end

          # @param missing [Array<String>] from {#missing_event_permissions}
          def render_missing_event_permissions(missing)
            render_error(
              code: Spree::Api::V3::ErrorHandler::ERROR_CODES[:access_denied],
              message: missing_event_permissions_message(missing),
              status: :forbidden,
              details: { required_permissions: missing }
            )
          end
        end
      end
    end
  end
end
