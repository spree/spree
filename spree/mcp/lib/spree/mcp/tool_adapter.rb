module Spree
  module Mcp
    # Turns a {Spree::AgentTool} into an `MCP::Tool` the protocol can offer.
    #
    # The whole adapter: a name, a title, a description, the tool's parameter
    # schema as JSON Schema, and a handler that runs the tool and shapes what
    # comes back.
    # Nothing about a tool is written twice — a tool registered by an extension
    # is offered over MCP with no MCP code anywhere near it.
    module ToolAdapter
      class << self
        # @param tool [Spree::AgentTool] instantiated for the caller's context
        # @param rate_limit [Spree::Mcp::RateLimit, nil] what the caller's tool calls count against
        # @return [Class<MCP::Tool>]
        def build(tool, rate_limit: nil)
          # The block is instance_exec'd on the generated tool class, so it
          # cannot call back into this module by name — `adapter` closes over
          # it instead.
          adapter = self

          ::MCP::Tool.define(
            name: tool.tool_name,
            title: tool.title,
            description: tool.description,
            input_schema: input_schema(tool),
            annotations: annotations(tool)
          ) { |**arguments| adapter.respond(tool, arguments, rate_limit: rate_limit) }
        end

        # The tool's arguments as the gem's schema object, built once per tool
        # class. Building one deep-copies and validates the schema, and an
        # action tool's schema is a whole request body: done on every request
        # for every tool, it was most of what answering `tools/list` cost.
        # Keyed weakly by the tool class, so a class replaced on a code reload
        # is let go with its schema.
        #
        # Every tool also takes an `intent` (see {Spree::AgentTools::Intent}).
        #
        # @param tool [Spree::AgentTool]
        # @return [MCP::Tool::InputSchema]
        def input_schema(tool)
          schemas[tool.class] ||= ::MCP::Tool::InputSchema.new(Spree::AgentTools::Intent.add_to(tool.class))
        end

        # Clients that gate confirmation on annotations rather than on a
        # server's word need every hint set explicitly: the protocol defaults
        # `destructiveHint` and `openWorldHint` to true, so a tool that says
        # nothing would be confirmed like a deletion that leaves the store.
        # Every write runs the same workflow the dashboard does, which can
        # email, charge a gateway or fire webhooks, so writes are open-world.
        # Reads of the store's own records are not, but an operation that only
        # reads is offered because it asks someone else: a tax provider, or
        # the storefront.
        #
        # @return [Hash]
        def annotations(tool)
          {
            read_only_hint: !tool.mutating?,
            destructive_hint: tool.destructive?,
            idempotent_hint: !tool.mutating?,
            open_world_hint: tool.mutating? || tool.is_a?(Spree::AgentTools::OperationTool)
          }
        end

        # A tool answers with a plain hash. A hash carrying `:error` is the
        # tool refusing — the model should read it and correct itself, so it
        # comes back as a tool error rather than a protocol error, which the
        # model never sees.
        #
        # A refusal carries more than its message: the resources that do
        # exist, the fields that can be filtered, the import's own column
        # names. Forwarding only `:error` threw all of that away, so a model
        # told "Unknown filter(s): notreal_eq" had to guess again instead of
        # reading the list the tool had already computed.
        #
        # Public because the definition block calls it through a closure.
        #
        # @param tool [Spree::AgentTool]
        # @param arguments [Hash]
        # @param rate_limit [Spree::Mcp::RateLimit, nil]
        # @return [MCP::Tool::Response]
        def respond(tool, arguments, rate_limit: nil)
          arguments = Spree::AgentTools::Intent.strip(tool.class, arguments.symbolize_keys.except(:server_context))
          # A missing or unknown keyword means the model filled the schema in
          # wrongly; naming the parameter lets it retry correctly. Checked
          # before the call rather than rescued from it, so an ArgumentError
          # raised inside the tool is a fault and is reported as one.
          mismatch = keyword_mismatch(tool, arguments)
          return ::MCP::Tool::Response.new([{ type: 'text', text: mismatch }], error: true) if mismatch

          result = rate_limit ? rate_limit.count(tool.context) { tool.call(**arguments) } : tool.call(**arguments)

          if result.is_a?(Hash) && result[:error].present?
            # What the refusal offered, by name, for Spree::AgentTools::CallLog.
            ActiveSupport::Notifications.instrument('refusal.spree_agent_tools',
                                                    offered: result.except(:error).compact_blank.keys.map(&:to_s))
            ::MCP::Tool::Response.new([{ type: 'text', text: refusal_text(result) }], error: true)
          else
            ActiveSupport::Notifications.instrument('refusal.spree_agent_tools', offered: []) if tool.refused?(result)
            ::MCP::Tool::Response.new([{ type: 'text', text: text_for(result) }], structured_content: result)
          end
        end

        private

        def schemas
          @schemas ||= ObjectSpace::WeakKeyMap.new
        end

        # @return [String, nil] what is wrong with the keywords, in Ruby's own words
        def keyword_mismatch(tool, arguments)
          parameters = tool.method(:call).parameters
          required = parameters.filter_map { |type, name| name if type == :keyreq }
          missing = required - arguments.keys
          return "missing keyword#{'s' if missing.many?}: #{missing.map(&:inspect).join(', ')}" if missing.any?
          return if parameters.any? { |type, _| type == :keyrest }

          unknown = arguments.keys - parameters.filter_map { |type, name| name if %i[key keyreq].include?(type) }
          "unknown keyword#{'s' if unknown.many?}: #{unknown.map(&:inspect).join(', ')}" if unknown.any?
        end

        # A line the client can show beside its confirmation prompt, and the
        # model can read without parsing the structured payload.
        # What the model reads.
        #
        # A client may render the structured half, the text half, or both —
        # the protocol does not say — so the text has to carry the answer
        # rather than point at it. Claude reads the text, so a payload that
        # travels only as structured content reaches the model as nothing:
        # a search answered "Found 1 match." with the match itself stripped,
        # and the model could not name what it had just found.
        #
        # A count is a description of an answer, never the answer. The only
        # text that may stand in for a payload is one the tool wrote itself.
        # The message, then whatever the refusal offered to correct it with.
        #
        # @param result [Hash]
        # @return [String]
        def refusal_text(result)
          hints = result.except(:error).compact_blank
          return result[:error].to_s if hints.empty?

          "#{result[:error]}\n#{JSON.generate(hints)}"
        end

        def text_for(result)
          return result.to_s unless result.is_a?(Hash)

          summary = result[:summary].presence
          return JSON.generate(result) if summary.nil?
          # The summary alone says what was done but not what it did it to,
          # so a write answered "Orders cancel R1002" and the model had to
          # fetch the order again to report the new status. Every other key
          # travels with it.
          return summary if result.keys == [:summary]

          "#{summary}\n#{JSON.generate(result)}"
        end
      end
    end
  end
end
