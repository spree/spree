require 'net/http'

module Spree
  module AgentTools
    # Sends what agents say about Spree's tools to spreecloud.io, where the
    # Spree team reads it to fix descriptions and refusals that mislead them.
    # A merchant's own developers cannot change a built-in tool, so feedback
    # that stays in the installation never reaches the people who can.
    #
    # Off in the test environment and on CI, and wherever the operator turned
    # it off: `Spree::Config.agent_feedback_reporting_enabled`,
    # `SPREE_AGENT_FEEDBACK_DISABLED`, or the usage-data switches
    # `SPREE_TELEMETRY_DISABLED` and `DO_NOT_TRACK`.
    #
    # Sent from a job, never inside the agent's request, with the same short
    # timeouts as the update check. Nothing identifies a person or a store:
    # the agent's message is scrubbed of email addresses and long numbers, a
    # tool or resource is named only when Spree ships it, and the client only
    # as one of {ClientName::NAMES}, never by the name the merchant gave its
    # registration.
    #
    # What failed is described by names Spree chose (see {CallLog}): the
    # resource, the error type, the Admin API's status, error code and the
    # fields it named, what the refusal offered, and which arguments were
    # given. Never their values. For an extension's tool or resource only the
    # error type, status and code are sent, because its names are its own.
    class FeedbackReport
      ENDPOINT = 'https://spreecloud.io/agent-feedback'.freeze
      KINDS = %w[stuck bug missing_tool suggestion].freeze
      SOURCES = %w[agent detected].freeze
      MESSAGE_LIMIT = 2_000
      OPEN_TIMEOUT = 2
      READ_TIMEOUT = 2
      TOTAL_TIMEOUT = 5
      EMAIL = /[^\s@<>"']+@[^\s@<>"']+\.[a-z]{2,}/i
      # Seven digits or more, allowing the separators a phone, card or account
      # number is written with. Shorter runs (a quantity, a year) are kept.
      LONG_NUMBER = /\+?\d(?:[\s.\-()]*\d){6,}/
      NAME = /\A[a-z][a-z0-9_]{0,63}\z/
      ARGUMENT = /\A[a-z][a-z0-9_]{0,63}(?:\.[a-z][a-z0-9_]{0,63})?\z/
      MAX_NAMES = 30

      class << self
        # @return [Boolean]
        def enabled?
          !Rails.env.test? &&
            !env_flag?('CI') &&
            Spree::Config.agent_feedback_reporting_enabled &&
            Spree::UpdateCheck.telemetry_enabled? &&
            !env_flag?('SPREE_AGENT_FEEDBACK_DISABLED')
        end

        # @param kind [String] one of {KINDS}
        # @param source [String] `agent` when the agent sent it, `detected`
        #   when Spree saw the agent's calls keep failing
        # @param tool [String, nil] the tool it is about
        # @param message [String, nil] the agent's own words
        # @param client [String, nil] the kind of client, one of {ClientName::NAMES}
        # @param details [Hash] what failed, from {CallLog#last_failure}, and
        #   `failures`, how many calls failed in a row
        # @return [void]
        def deliver_later(kind:, source:, tool: nil, message: nil, client: nil, details: {})
          return unless enabled?

          Spree::AgentTools::ReportFeedbackJob.perform_later(
            kind: kind.to_s, source: source.to_s, tool: tool, message: scrub(message), client: client,
            details: details.to_h.symbolize_keys
          )
        end

        # The body spreecloud.io receives.
        #
        # @return [Hash]
        def payload(kind:, source:, tool: nil, message: nil, client: nil, details: {})
          tool = built_in_tool(tool)
          {
            kind: KINDS.include?(kind) ? kind : nil,
            source: SOURCES.include?(source) ? source : nil,
            tool: tool,
            message: scrub(message),
            client: Spree::AgentTools::ClientName::NAMES.include?(client) ? client : nil,
            spree_version: Spree.version,
            install_id: Spree.install_id
          }.merge(failure(tool, details.to_h.symbolize_keys)).compact
        end

        # @return [Boolean] whether spreecloud.io accepted it
        def deliver(**attributes)
          uri = URI(ENDPOINT)
          response = Timeout.timeout(TOTAL_TIMEOUT) do
            Net::HTTP.start(uri.host, uri.port, use_ssl: true, max_retries: 0,
                                                open_timeout: OPEN_TIMEOUT, read_timeout: READ_TIMEOUT) do |http|
              http.post(uri.request_uri, payload(**attributes).to_json, 'Content-Type' => 'application/json')
            end
          end
          response.is_a?(Net::HTTPSuccess)
        rescue StandardError => e
          Rails.error.report(e, handled: true, severity: :warning, source: 'spree.agent_feedback')
          false
        end

        # @param message [String, nil]
        # @return [String, nil] on one line, without email addresses or long numbers
        def scrub(message)
          return if message.blank?

          message.to_s.gsub(EMAIL, '[email]').gsub(LONG_NUMBER, '[number]').squish.truncate(MESSAGE_LIMIT)
        end

        private

        def failure(tool, details)
          described = {
            error_type: names(details[:error_type]).first,
            api_status: integer_in(details[:api_status], 400..599),
            api_error_code: names(details[:api_error_code]).first,
            failures: integer_in(details[:failures], 1..1_000)
          }
          resource = built_in_resource(details[:resource]) if tool
          return described if tool.nil? || (details[:resource].present? && resource.nil?)

          described.merge(
            resource: resource,
            api_error_fields: names(details[:api_error_fields]).presence,
            refusal_offered: names(details[:refusal_offered]).presence,
            arguments: Array(details[:arguments]).map(&:to_s).grep(ARGUMENT).first(MAX_NAMES).presence
          )
        end

        def names(values)
          Array(values).map(&:to_s).grep(NAME).first(MAX_NAMES)
        end

        def integer_in(value, range)
          value if value.is_a?(Integer) && range.cover?(value)
        end

        # Like a tool, a resource is named only when Spree's own document
        # describes it.
        def built_in_resource(key)
          entry = Spree::AgentTools::ResourceMap.find(key) if key.is_a?(String)
          return unless entry && defined?(Spree::Api::AdminDocument)

          path = entry.api_path(:index) || entry.api_path(:show)
          key if path && Spree::Api::AdminDocument.source_of(path.gsub(/:([a-z_]+)/, '{\\1}'), :get) == 'spree_api'
        end

        # An extension's or the host app's tool names its own business, so
        # only a tool Spree defines is named. Action tools are built from the
        # Admin API operations, an extension's included, so they count as
        # Spree's only when their operation is in Spree's own document.
        def built_in_tool(name)
          return if name.blank?

          tool_class = Spree.admin_agent_tools.find { |klass| klass.tool_name == name.to_s }
          return if tool_class.nil?

          built_in = if tool_class.respond_to?(:operation)
                       defined?(Spree::Api::AdminDocument) &&
                         Spree::Api::AdminDocument.source_of(tool_class.operation.path, tool_class.operation.verb) == 'spree_api'
                     else
                       tool_class.name.to_s.start_with?('Spree::')
                     end
          name.to_s if built_in
        end

        def env_flag?(name)
          ActiveModel::Type::Boolean.new.cast(ENV[name].presence) == true
        end
      end
    end
  end
end
