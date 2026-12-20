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
        # Agents reach it only through the storefront, which forwards `/mcp`
        # on its own domain here with its own server-side publishable key and
        # reports the agent's address in X-Spree-Buyer-IP. A Store API
        # controller, so that key authenticates, selects the store and
        # resolves the channel as it does everywhere else.
        #
        # See docs/plans/6.2-store-mcp-and-ucp.md.
        class McpController < Spree::Api::V3::Store::BaseController
          # Runs ahead of the key check, so a bearer token is refused with a
          # reason even when a publishable key came with it.
          prepend_before_action :refuse_authorization_header!
          before_action :refuse_key_that_is_not_server_side!

          # Counted by its own limit, per key and caller address, ahead of
          # every other check so a flood of bad keys is counted too. The Store
          # API calls a tool makes for the request are not counted again.
          RATE_LIMIT_SCOPE = 'store_mcp'.freeze
          rate_limit to: Spree::Api::Config[:rate_limit_store_mcp], within: Spree::Api::Config[:rate_limit_window].seconds,
                     store: Rails.cache, scope: RATE_LIMIT_SCOPE, by: :rate_limit_bucket,
                     with: -> { render_rate_limited(limit: rate_limit_ceiling) },
                     prepend: true

          # Each tool call reaches the Store API, which applies the store's
          # sign-in requirement itself; the tool reports it to the model.
          allow_guest_storefront_access!

          def create
            # `RequestSizeLimit` has already measured the body and refused one
            # over the API's limit, whether or not it stated a length.
            body = request.body.read
            return refuse_batch if body.lstrip.start_with?('[')

            answer = server.handle_json(body)
            # A notification has no answer, and the transport says so with 202.
            return head :accepted if answer.nil?

            render json: answer, content_type: 'application/json'
          end

          private

          def server
            Spree::Mcp::Server.for(agent_context, registry: Spree.store_agent_tools, conversation: conversation,
                                                  request_id: request.request_id, user_agent: request.user_agent)
          end

          def rate_limit_scope
            RATE_LIMIT_SCOPE
          end

          def rate_limit_ceiling
            Spree::Api::Config[:rate_limit_store_mcp]
          end

          # The agent's address, as the storefront reported it. A session id
          # the caller picks could start a new record of its calls on every
          # request.
          def conversation
            "ip:#{client_ip}"
          end

          # A dispatched call carries the storefront's key and nothing that
          # names a person, so every tool reads as a guest would. It repeats
          # the channel header the storefront sent, so the Store API resolves
          # the same channel, and the agent's address, so a log or a record
          # inside a call sees who it is for. The scheme keeps an app that
          # forces SSL from redirecting each call. The request was counted
          # here already.
          def agent_context
            Spree::AgentTools::Context.new(
              store: current_store,
              api_key: current_api_key,
              request_headers: { 'HTTP_HOST' => request.host_with_port, 'HTTP_X_SPREE_API_KEY' => current_api_key.token },
              rack_env: {
                'HTTP_X_SPREE_CHANNEL' => request.headers[CHANNEL_HEADER].presence,
                'HTTP_X_SPREE_BUYER_IP' => buyer_ip,
                'REMOTE_ADDR' => client_ip,
                'rack.url_scheme' => request.scheme,
                'HTTPS' => request.ssl? ? 'on' : 'off',
                Spree::Api::V3::RateLimitHeaders::COUNTED_ENV_KEY => true
              }.compact
            )
          end

          # Only the storefront's own server holds a server-side key, so only
          # its forward can call this endpoint. A key that is not server-side
          # is published in a browser, and an agent holding it would bypass
          # the storefront.
          def refuse_key_that_is_not_server_side!
            return if current_api_key.nil? || current_api_key.server_side?

            render_error(
              code: ERROR_CODES[:access_denied],
              message: 'This endpoint takes only a server-side publishable key. Agents reach the store at /mcp on its ' \
                       'storefront, which forwards the call here with its own key. A storefront whose key is not ' \
                       'server-side must make it server-side in the dashboard.',
              status: :forbidden
            )
          end

          # One HTTP request is one unit of the rate limit, and a batch would
          # make it carry any number of messages: a few hundred tools/list
          # entries build megabytes of response for one unit. MCP removed
          # JSON-RPC batching in its 2025-06-18 revision, so no current client
          # sends one.
          def refuse_batch
            render json: {
              jsonrpc: '2.0',
              id: nil,
              error: {
                code: -32_600,
                message: 'Batches are not supported on this endpoint. Send one JSON-RPC request at a time.'
              }
            }, status: :bad_request
          end

          # Signing in is not offered here yet, so a token is a credential for
          # another surface: an admin's, or a customer's this endpoint would
          # silently ignore. Refusing says so rather than answering as a guest.
          def refuse_authorization_header!
            return if request.headers['Authorization'].blank?

            render_error(
              code: ERROR_CODES[:invalid_token],
              message: 'This endpoint takes only a server-side publishable API key (pk_...), in the X-Spree-Api-Key ' \
                       'header. Signing in is not supported here yet, so remove the Authorization header. ' \
                       'The store back office has its own MCP endpoint at /api/v3/admin/mcp.',
              status: :unauthorized
            )
          end
        end
      end
    end
  end
end
