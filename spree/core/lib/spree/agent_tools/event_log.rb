module Spree
  module AgentTools
    # Writes the agent tool events (`spree.agent_tools.*`, and the MCP
    # server's own `spree.mcp.*`) to the Rails log,
    # one JSON line each, so an installation that subscribes nothing of its own
    # still keeps a record of what agents did and said. JSON keeps whatever an
    # agent wrote on one line, so it cannot forge a line of its own.
    #
    # Turned off with `Spree::Config.log_agent_tool_events = false`, for an
    # installation that ships the events elsewhere through its own subscriber.
    class EventLog
      PREFIXES = %w[spree.agent_tools. spree.mcp.].freeze
      WARNINGS = %w[spree.agent_tools.agent_stuck].freeze

      class << self
        # @return [void]
        def subscribe
          Rails.event.subscribe(new) { |event| event[:name].to_s.start_with?(*PREFIXES) }
        end
      end

      # Rails event subscriber interface.
      def emit(event)
        return unless Spree::Config.log_agent_tool_events

        line = "[Spree] #{event[:name]} #{event[:payload].to_json}"
        WARNINGS.include?(event[:name]) ? Rails.logger.warn(line) : Rails.logger.info(line)
      end
    end
  end
end
