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
        # A client that can send only a URL puts the key at the end of it,
        # `/api/v3/store/mcp/pk_...`. That key is read in place of the header,
        # so authentication, the store, the channel and the rate limit treat
        # the request as they would one with the header.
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
            # `RequestSizeLimit` has already measured the body and refused one
            # over the API's limit, whether or not it stated a length.
            body = request.body.read
            return refuse_batch if body.lstrip.start_with?('[')

            server = Spree::Mcp::Server.for(agent_context, registry: Spree.store_agent_tools)
            answer = server.handle_json(body)
            # A notification has no answer, and the transport says so with 202.
            return head :accepted if answer.nil?

            render json: answer, content_type: 'application/json'
          end

          private

          # The header wins when both are sent: it is the documented way, and
          # the URL form exists only for clients that cannot send one. Only
          # the path is read, never the query string or the body.
          def extract_api_key
            super || url_api_key
          end

          def url_api_key
            request.path_parameters[:publishable_key].presence
          end

          # A refused key from the URL is described as one: the generic hints
          # point at the header. The key itself is never repeated.
          def publishable_key_hint
            return super if request.headers['X-Spree-Api-Key'].present? || url_api_key.nil?

            if key_of_type?(url_api_key, 'secret')
              'This URL ends in a secret API key (sk_...). The store MCP server takes a publishable key (pk_...). ' \
                'A secret key in a URL is exposed to everything that records the URL, so revoke it in the dashboard ' \
                'and create a new one.'
            elsif key_of_type?(url_api_key, 'publishable')
              'The publishable key at the end of this URL is unknown or revoked. Copy a current one from the dashboard.'
            else
              'The last part of this URL must be the store\'s publishable API key (pk_...).'
            end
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

          # A dispatched call carries the publishable key and nothing that
          # names a person, so every tool reads as a guest would. The key is
          # the one that authenticated, so a key from the URL travels in the
          # header the Store API reads.
          def agent_context
            forwarded = request.env.slice('HTTP_HOST', 'HTTP_X_SPREE_CHANNEL')
            forwarded['HTTP_X_SPREE_API_KEY'] = current_api_key.token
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
              message: 'This endpoint takes only a publishable API key (pk_...), in the X-Spree-Api-Key header ' \
                       'or at the end of its URL. ' \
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
