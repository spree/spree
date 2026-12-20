module Spree
  module Api
    module V3
      module Store
        # Only the storefront's own server calls the store MCP endpoint and
        # reads the UCP profile: agents reach both through the storefront. A
        # publishable key that is not server-side is published in a browser,
        # and an agent holding it would bypass the storefront.
        module ServerSideKeyOnly
          extend ActiveSupport::Concern

          included do
            before_action :refuse_key_that_is_not_server_side!
          end

          private

          def refuse_key_that_is_not_server_side!
            return if current_api_key.nil? || current_api_key.server_side?

            render_error(
              code: ErrorHandler::ERROR_CODES[:access_denied],
              message: 'This endpoint takes only a server-side publishable key. Agents reach the store at /mcp on its ' \
                       'storefront, which forwards the call here with its own key. Create a new server-side publishable ' \
                       'key for the storefront\'s server in the dashboard. Never turn on server-side for a key that ' \
                       'was ever public, such as one in a browser or an app.',
              status: :forbidden
            )
          end
        end
      end
    end
  end
end
