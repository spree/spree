module Spree
  module Api
    module V3
      module Admin
        module Concerns
          # An endpoint receives the full record each event is about, so the
          # webhooks permission alone cannot route events to a URL: the caller
          # must also hold the permissions {Spree::WebhookEndpoint.permissions_to_receive}
          # and {Spree::WebhookEndpoint#permissions_to_repoint} name.
          module WebhookReceivePermissions
            private

            # Renders 403 naming the permissions the caller lacks.
            #
            # @param required [Array<String>] permission keys
            # @return [Boolean] true when it rendered
            def reject_missing_receive_permissions(required)
              missing = required.reject { |key| holds_permission?(key) }
              return false if missing.empty?

              render_error(
                code: Spree::Api::V3::ErrorHandler::ERROR_CODES[:access_denied],
                message: "Receiving these events requires the #{missing.to_sentence} permission",
                status: :forbidden,
                details: { required_permissions: missing }
              )
              true
            end
          end
        end
      end
    end
  end
end
