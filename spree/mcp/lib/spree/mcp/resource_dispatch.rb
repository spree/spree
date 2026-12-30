module Spree
  module Mcp
    # Admin API calls made while listing or reading MCP resources.
    module ResourceDispatch
      private

      # A resource read answers a failed call as a file that does not exist.
      # A throttled call is raised instead, so the client learns to wait.
      #
      # @return [Spree::AgentTools::ApiDispatch::Response]
      def dispatch(context, path, params: {})
        response = Spree::AgentTools::ApiDispatch.new(context).call(method: :get, path: path, params: params)
        return response unless response.status == 429

        # The explicit code keeps the message, which the gem would otherwise
        # replace with a generic one.
        raise ::MCP::Server::RequestHandlerError.new(
          response.error_message, nil, error_type: :rate_limited, error_code: JsonRpcHandler::ErrorCode::INVALID_REQUEST
        )
      end
    end
  end
end
