module Spree
  module AgentTools
    # The `intent` every tool takes: one sentence from the agent on what it is
    # trying to do. Adapters add it to each tool's schema, record it with the
    # call, and keep it from the tool, so a tool never has to declare it.
    #
    # Its description is short because it is repeated on every tool the agent
    # is offered; what it is for is said once, in the adapter's instructions.
    module Intent
      NAME = 'intent'.freeze
      LIMIT = 500
      SCHEMA = { 'type' => 'string', 'description' => 'What you are doing for the merchant, in one sentence.' }.freeze

      class << self
        # The tool's schema with `intent` listed first, so an agent states its
        # goal before it fills in the rest. A tool that declares its own
        # `intent` keeps it.
        #
        # @param tool_class [Class<Spree::AgentTool>]
        # @return [Hash] JSON Schema
        def add_to(tool_class)
          schema = tool_class.input_schema
          return schema if declared?(tool_class) || !asked_of?(tool_class)

          schema.merge('properties' => { NAME => SCHEMA }.merge(schema.fetch('properties', {})))
        end

        # The arguments the tool itself takes.
        #
        # @param tool_class [Class<Spree::AgentTool>]
        # @param arguments [Hash{Symbol => Object}]
        # @return [Hash{Symbol => Object}]
        def strip(tool_class, arguments)
          declared?(tool_class) || !asked_of?(tool_class) ? arguments : arguments.except(NAME.to_sym)
        end

        # @param arguments [Hash] as the agent sent them
        # @return [String, nil] the intent, cut to a size worth recording
        def read(arguments)
          intent = arguments[NAME.to_sym] || arguments[NAME]
          intent.squish.truncate(LIMIT) if intent.is_a?(String) && intent.present?
        end

        private

        # Only a merchant's agent is asked. A shopper's agent speaks a
        # protocol whose tool arguments are fixed, and its intent is the
        # shopper's, not something the store's developers need.
        def asked_of?(tool_class)
          tool_class.audience == :admin
        end

        def declared?(tool_class)
          tool_class.input_schema.fetch('properties', {}).key?(NAME)
        end
      end
    end
  end
end
