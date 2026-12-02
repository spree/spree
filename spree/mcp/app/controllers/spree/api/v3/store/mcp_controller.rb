module Spree
  module Api
    module V3
      module Store
        # The store MCP endpoint: `POST /api/v3/store/mcp`.
        #
        # The shopper's counterpart of the admin endpoint, and a separate one
        # rather than a mode of it: a single endpoint deciding per request
        # whether its caller is a shopper or a merchant is how one gets
        # treated as the other. Its tools come from {Spree.store_agent_tools}
        # only, and each reads the Store API as a storefront would.
        #
        # A Store API controller, so the publishable key authenticates,
        # selects the store and counts against the Store API's rate limit
        # exactly as it does everywhere else. The key is public, which is why
        # the endpoint only reads.
        #
        # See docs/plans/6.1-store-mcp-server.md.
        class McpController < Spree::Api::V3::Store::BaseController
          # Runs ahead of the key check, so a bearer token is refused with a
          # reason even when a publishable key came with it.
          prepend_before_action :refuse_authorization_header!

          # Each tool call reaches the Store API, which applies the store's
          # sign-in requirement itself; the tool reports it to the model.
          allow_guest_storefront_access!

          def create
            server = Spree::Mcp::Server.for(agent_context, registry: Spree.store_agent_tools)
            render json: server.handle_json(request.body.read), content_type: 'application/json'
          end

          private

          # A dispatched call carries the publishable key and nothing that
          # names a person, so every tool reads as a guest would.
          def agent_context
            forwarded = request.env.slice('HTTP_X_SPREE_API_KEY', 'HTTP_HOST', 'HTTP_X_SPREE_CHANNEL')
            Spree::AgentTools::Context.new(
              store: current_store,
              api_key: current_api_key,
              request_headers: forwarded.merge('REMOTE_ADDR' => request.remote_ip)
            )
          end

          # Signing in is not offered here yet, so a token is a credential for
          # another surface — an admin's, or a customer's this endpoint would
          # silently ignore. Refusing says so rather than answering as a guest.
          def refuse_authorization_header!
            return if request.headers['Authorization'].blank?

            render_error(
              code: ERROR_CODES[:invalid_token],
              message: 'This endpoint takes only a publishable API key (pk_...) in the X-Spree-Api-Key header. ' \
                       'Signing in is not supported here yet, so remove the Authorization header. ' \
                       'The store back office has its own MCP endpoint at /api/v3/admin/mcp.',
              status: :unauthorized
            )
          end
        end
      end
    end
  end
end
