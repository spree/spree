module Spree
  module Mcp
    # What one MCP request leaves behind for the people running the store.
    #
    # - A tool that raises, or a server fault, is reported to `Rails.error`
    #   with the source `spree.mcp`. A protocol mistake the client can
    #   correct, such as an unknown tool name, is not reported.
    # - A tool call is recorded by {Spree::AgentTools::CallLog}: an event, a
    #   report for an Admin API server error behind a refusal, and stuck
    #   detection.
    # - Any other request (`tools/list`, `resources/read`, …) is a
    #   `spree.mcp.request` event.
    # - Every request is a `request.spree_mcp` notification, which
    #   `spree_opentelemetry` turns into a span.
    #
    # Recording never breaks a request: a failure in it is reported and the
    # answer the tool gave stands.
    class Observability
      # @param context [Spree::AgentTools::Context]
      # @param registry [Spree::AgentTools::Registry] the surface's tools
      # @param client [Spree::OauthApplication, nil] the client the token was issued to
      # @param conversation [String, nil] what tells this client's conversations apart
      # @param request_id [String, nil]
      # @param user_agent [String, nil]
      def initialize(context, registry: Spree.admin_agent_tools, client: nil, conversation: nil, request_id: nil, user_agent: nil)
        @registry = registry
        @call_log = Spree::AgentTools::CallLog.new(
          context, surface: 'mcp', registry: registry, client: client&.name, oauth_application_id: client&.prefixed_id,
                   conversation: conversation, request_id: request_id, user_agent: user_agent
        )
      end

      # The gem lays this over the host app's global configuration, but takes
      # the validation and instrumentation switches from it whether set or
      # not, so they are copied across. A reporter the host app set itself
      # still hears everything it heard before.
      #
      # @return [MCP::Configuration]
      def configuration
        global = ::MCP.configuration

        ::MCP::Configuration.new(
          validate_tool_call_arguments: global.validate_tool_call_arguments,
          validate_tool_call_results: global.validate_tool_call_results,
          instrument_server_context: global.instrument_server_context?,
          exception_reporter: lambda do |error, details|
            global.exception_reporter.call(error, details) if global.exception_reporter?
            report_exception(error)
          end,
          around_request: method(:around_request)
        )
      end

      private

      attr_reader :call_log, :registry

      # Only failures of the server's own: what the gem wraps as an internal
      # error, or the exception a tool raised. The context the gem passes
      # carries the tool's arguments, so the tool name comes from the
      # request's instrumentation data instead.
      def report_exception(error)
        return if error.is_a?(::MCP::Server::RequestHandlerError) && error.error_type != :internal_error

        details = call_log.caller.merge(mcp_method: @request_data&.dig(:method), tool: tool_name(@request_data)).compact
        Rails.error.report(error, handled: true, severity: :error, source: 'spree.mcp', context: details)
      rescue StandardError
        nil
      end

      def around_request(data, &)
        @request_data = data
        notification = { method: data[:method], client: call_log.caller[:client] }

        ActiveSupport::Notifications.instrument('request.spree_mcp', notification) do
          started_at = Process.clock_gettime(Process::CLOCK_MONOTONIC)
          result, seen = call_log.watch(&)
          result
        ensure
          duration = Process.clock_gettime(Process::CLOCK_MONOTONIC) - started_at
          record(data, result, duration, seen || {}, notification)
        end
      end

      # A tool's refusal answers the model, which can correct itself; an
      # error never reached the tool or broke inside it.
      def record(data, result, duration, seen, notification)
        identify_client(data)
        error_type = data[:error]&.to_s
        outcome = if (result.is_a?(Hash) && result[:isError]) || !seen[:refusal].nil? then 'refused'
                  elsif error_type then 'error'
                  else 'ok'
                  end
        server_error = Array(seen[:dispatches]).any? { |dispatch| dispatch[:status].to_i >= 500 }
        notification.merge!(tool: tool_name(data), outcome: server_error ? 'error' : outcome)

        if data[:method] == 'tools/call'
          arguments = data[:tool_arguments].is_a?(Hash) ? data[:tool_arguments] : {}
          call_log.record(tool: tool_name(data), intent: Spree::AgentTools::Intent.read(arguments), arguments: arguments,
                          outcome: outcome, error_type: error_type, duration: duration, seen: seen)
        else
          Rails.event.notify('spree.mcp.request', call_log.caller.merge(
            method: data[:method].to_s, outcome: outcome, error_type: error_type, duration_ms: (duration * 1000).round(1)
          ).compact)
        end
      rescue StandardError => e
        Rails.error.report(e, handled: true, source: 'spree.mcp')
      end

      # The client names itself when the conversation starts (`initialize`),
      # and a newer client on every request.
      def identify_client(data)
        name = data[:client].is_a?(Hash) ? (data[:client][:name] || data[:client]['name']) : nil
        call_log.identify_client(name) if name.is_a?(String)
      end

      # The name of a tool Spree has. Any other name is whatever the client
      # sent, of any length or type, so it goes nowhere.
      def tool_name(data)
        name = data&.dig(:tool_name)
        name if registry.any? { |tool_class| tool_class.tool_name == name }
      end
    end
  end
end
