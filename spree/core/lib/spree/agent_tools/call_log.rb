require 'digest'

module Spree
  module AgentTools
    # What an adapter records about each tool call, so the people running the
    # store can see what agents do and where they struggle.
    #
    # - Every call is a `spree.agent_tools.tool_call` event on `Rails.event`.
    # - An Admin API request a tool made that answered with a server error is
    #   reported to `Rails.error` as {DispatchFailed}. The tool turns it into
    #   a refusal, so it would otherwise look like the agent's mistake.
    # - An agent whose calls keep failing is reported to `Rails.error` as
    #   {AgentStuck} and sent as a `spree.agent_tools.agent_stuck` event, once
    #   per run of failures.
    # - The last failed call of a conversation is kept for a while
    #   ({#last_failure}), so feedback the agent sends about it says what failed.
    #
    # A failed call is described by names Spree chose, never by what the
    # agent sent: the tool, the resource, which arguments were given (not
    # their values), the Admin API's error code and the fields it named, and
    # what the refusal offered to correct the call with.
    #
    # Recording never raises: a failure here is reported and the tool call's
    # own answer stands.
    class CallLog
      # This many failed calls in one conversation, with none succeeding
      # between them, mean the agent is stuck.
      STUCK_AFTER = 5
      # How long a run of failures lasts from its first failure.
      STUCK_WINDOW = 15.minutes
      SERVER_ERROR = 500
      CLIENT_ERROR = 400
      # A conversation's client is learned once, when it starts, and a
      # stateless server must remember it for the requests that follow.
      CLIENT_MEMORY = 30.days
      # What a tool or an argument is called: lowercase words joined by
      # underscores. Anything else is left out.
      NAME = /\A[a-z][a-z0-9_]{0,63}\z/
      MAX_NAMES = 30
      # Keys under these are the merchant's own, not the tool's.
      OPAQUE_ARGUMENTS = %w[metadata public_metadata private_metadata].freeze
      WATCHED = /\A(?:dispatch|refusal)\.spree_agent_tools\z/

      class << self
        # Stuck detection counts in `Rails.cache`. With a store that keeps
        # nothing it cannot count, which is said once per process rather than
        # failing quietly.
        def warn_if_untracked
          return if @warned || !Rails.cache.is_a?(ActiveSupport::Cache::NullStore)

          @warned = true
          Rails.logger.warn('[Spree] agent stuck detection is off: Rails.cache is a null store')
        end
      end

      # @param context [Spree::AgentTools::Context]
      # @param surface [String] the adapter recording, such as `mcp`
      # @param registry [Spree::AgentTools::Registry] the tools the caller is
      #   offered. On the store's, a stuck agent is recorded but not reported
      #   to the merchant: anyone holding the public key could flood them.
      # @param client [String, nil] the name the client was registered under, such as `Claude`
      # @param oauth_application_id [String, nil] the prefixed id of the client's registration
      # @param conversation [String, nil] what tells one conversation from
      #   another, when the adapter knows; it is stored only as a digest
      # @param request_id [String, nil] the request the call arrived on
      # @param user_agent [String, nil] the request's User-Agent header, used
      #   to name the client when it has not named itself
      def initialize(context, surface:, registry: Spree.admin_agent_tools, client: nil, oauth_application_id: nil,
                     conversation: nil, request_id: nil, user_agent: nil)
        @context = context
        @registry = registry
        @caller = {
          surface: surface,
          store_id: context.store.prefixed_id,
          principal_id: context.principal.try(:prefixed_id),
          client: client.to_s.squish.truncate(100).presence,
          oauth_application_id: oauth_application_id,
          conversation: digest(context.principal, oauth_application_id, conversation),
          request_id: request_id
        }.compact
        # A refreshed token starts a new conversation key, so a registered
        # client is remembered by its registration rather than the conversation.
        @client_owner = oauth_application_id ? digest(context.principal, oauth_application_id, nil) : @caller[:conversation]
        @remembered_client = remembered_client
        @caller[:agent_client] = @remembered_client || Spree::AgentTools::ClientName.identify(user_agent)
        @caller.compact!
        context.call_log = self
      end

      # @return [Hash] who is calling, for every event and report
      attr_reader :caller

      # @return [String, nil] the kind of client, one of {ClientName::NAMES}
      def agent_client
        caller[:agent_client]
      end

      # Remembers the name the client gave itself when the conversation
      # started, for this request and the ones that follow.
      #
      # @param name [String, nil] the client's own name, such as `claude-ai`
      # @return [void]
      def identify_client(name)
        agent_client = Spree::AgentTools::ClientName.identify(name)
        return if agent_client.nil? || agent_client == @remembered_client

        caller[:agent_client] = @remembered_client = agent_client
        Rails.cache.write(client_key, agent_client, expires_in: CLIENT_MEMORY)
      rescue StandardError => e
        Rails.error.report(e, handled: true, source: 'spree.agent_tools')
      end

      # The last call of this conversation that failed, while its run of
      # failures could still be going.
      #
      # @return [Hash, nil] see {#describe}
      def last_failure
        Rails.cache.read(failure_key)
      rescue StandardError => e
        Rails.error.report(e, handled: true, source: 'spree.agent_tools')
        nil
      end

      # Runs the block and collects the failed Admin API requests it makes and
      # what a refusal offered. The subscriber is process-wide, so what calls
      # running at the same time in other threads do is left out.
      #
      # @return [Array(Object, Hash)] the block's result, and what was seen:
      #   `:dispatches` (each failed request) and `:refusal` (the names of
      #   what the refusal offered)
      def watch(&)
        seen = { dispatches: [], refusal: nil }
        owner = ActiveSupport::IsolatedExecutionState.context
        collect = lambda do |name, _started, _finished, _id, payload|
          next unless ActiveSupport::IsolatedExecutionState.context.equal?(owner)

          if name.start_with?('refusal.')
            seen[:refusal] = Array(payload[:offered])
          elsif payload[:status].to_i >= CLIENT_ERROR
            seen[:dispatches] << payload.slice(:method, :path, :route, :status, :request_id, :error_code, :error_fields)
          end
        end

        result = ActiveSupport::Notifications.subscribed(collect, WATCHED, &)
        [result, seen]
      end

      # @param tool [String, nil]
      # @param intent [String, nil]
      # @param outcome [String] `ok`, `refused` or `error`
      # @param error_type [String, nil] why it failed, when it did
      # @param duration [Float] seconds
      # @param arguments [Hash, nil] what the agent sent, read only for names
      # @param seen [Hash] from {#watch}
      # @return [void]
      def record(tool:, intent:, outcome:, duration:, error_type: nil, arguments: nil, seen: {})
        dispatches = Array(seen[:dispatches])
        server_errors = dispatches.select { |dispatch| dispatch[:status].to_i >= SERVER_ERROR }
        if server_errors.any?
          outcome = 'error'
          error_type = 'server_error'
        end
        call = { tool: tool.to_s.presence, intent: intent, outcome: outcome, error_type: error_type,
                 duration_ms: (duration * 1000).round(1) }.compact

        Rails.event.notify('spree.agent_tools.tool_call', caller.merge(call))
        server_errors.each { |failure| report_server_error(call, failure) }
        failure = describe(call, arguments, dispatches.last, seen[:refusal]) unless call[:outcome] == 'ok'
        remember_failure(failure)
        track(call, failure)
      rescue StandardError => e
        Rails.error.report(e, handled: true, source: 'spree.agent_tools')
      end

      private

      attr_reader :context, :registry

      # A failed call in names Spree chose.
      def describe(call, arguments, dispatch, offered)
        tool_class = registry.find { |klass| klass.tool_name == call[:tool] }
        {
          tool: call[:tool],
          resource: resource_of(tool_class, arguments),
          error_type: call[:error_type] || call[:outcome],
          api_status: dispatch&.dig(:status),
          api_error_code: names([dispatch&.dig(:error_code)]).first,
          api_error_fields: names(dispatch&.dig(:error_fields)).presence,
          refusal_offered: names(offered).presence,
          arguments: argument_names(tool_class, arguments).presence
        }.compact
      end

      def resource_of(tool_class, arguments)
        return unless tool_class && arguments.is_a?(Hash)
        return unless tool_class.input_schema.fetch('properties', {}).key?('resource')

        resource = arguments[:resource] || arguments['resource']
        resource.to_s if resource.is_a?(String) && Spree::AgentTools::ResourceMap.find(resource)
      end

      # The arguments the tool declares that were given, and one level of
      # the keys inside an object argument, such as `filters.status_eq`,
      # when they name a field, filter or attribute of the resource. Any
      # other key is the agent's own text.
      def argument_names(tool_class, arguments)
        return [] unless tool_class && arguments.is_a?(Hash)

        declared = tool_class.input_schema.fetch('properties', {}).keys - [Spree::AgentTools::Intent::NAME]
        entry = Spree::AgentTools::ResourceMap.find(resource_of(tool_class, arguments)) if resource_of(tool_class, arguments)
        given = arguments.flat_map do |key, value|
          key = key.to_s
          next [] unless declared.include?(key)
          next [key] unless value.is_a?(Hash) && entry && OPAQUE_ARGUMENTS.exclude?(key)

          [key] + names(value.keys).select { |inner| known_key?(entry, inner) }.map { |inner| "#{key}.#{inner}" }
        end
        given.first(MAX_NAMES)
      end

      def known_key?(entry, key)
        return true if entry.filterable_scopes.include?(key) || entry.writable_attribute_names.include?(key)

        entry.filterable_fields.any? do |field|
          key == field || (key.start_with?("#{field}_") && Ransack::Predicate.names.include?(key.delete_prefix("#{field}_")))
        end
      end

      def names(values)
        Array(values).map(&:to_s).grep(NAME).first(MAX_NAMES)
      end

      def report_server_error(call, failure)
        Rails.error.report(
          Spree::AgentTools::DispatchFailed.new("The API answered #{failure[:status]} to an agent tool"),
          handled: true, severity: :error, source: 'spree.agent_tools',
          context: caller.merge(tool: call[:tool], dispatch: dispatch_details(failure)).compact
        )
      end

      def dispatch_details(failure)
        failure.slice(:method, :status, :request_id).merge(path: failure[:route] || route_of(failure[:path]))
      end

      # A tool puts what the agent named a record by into the path when it
      # cannot resolve it, and that may be a customer's email. The matched
      # route's pattern is reported instead; this is the fallback when none
      # matched, keeping only the route's own words and prefixed ids.
      def route_of(path)
        path.to_s.split('?').first.to_s.split('/').map do |segment|
          segment.match?(/\A(?:[a-z_]*|v\d+)\z/) || Spree::PrefixedId.prefixed_id?(segment) ? segment : ':value'
        end.join('/')
      end

      # A refusal is often how an agent learns: it reads the message and
      # corrects itself. So a tool's first refusal in a run does not count,
      # and a second one from the same tool does. Errors always count.
      #
      # Counted with atomic increments, so parallel calls neither lose a
      # failure nor report one run twice.
      def track(call, failure)
        self.class.warn_if_untracked
        return Rails.cache.delete(run_key) if call[:outcome] == 'ok'

        # Written only when absent, so calls failing at once join one run.
        Rails.cache.write(run_key, SecureRandom.hex(6), unless_exist: true, expires_in: STUCK_WINDOW)
        run = Rails.cache.read(run_key)
        return if run.nil?

        if call[:outcome] == 'refused'
          refusals = Rails.cache.increment("#{run_key}/#{run}/refused/#{call[:tool]}", 1, expires_in: STUCK_WINDOW)
          return if refusals.to_i < 2
        end

        count = Rails.cache.increment("#{run_key}/#{run}/count", 1, expires_in: STUCK_WINDOW)
        report_stuck(call, failure) if count == STUCK_AFTER
      end

      # The tool and the reason travel as context, not in the error's text,
      # so an error tracker groups every stuck agent together.
      def report_stuck(call, failure)
        details = caller.merge(failure).merge(failures: STUCK_AFTER, intent: call[:intent]).compact
        Rails.event.notify('spree.agent_tools.agent_stuck', details)
        # A shopper's agent holds a public key and names its own conversation,
        # so anyone could start runs at will: nothing reaches the error
        # tracker or the merchant from that surface.
        return unless registry.audience == :admin

        Rails.error.report(Spree::AgentTools::AgentStuck.new("Agent's last #{STUCK_AFTER} tool calls failed"),
                           handled: true, severity: :warning, source: 'spree.agent_tools', context: details.except(:intent))
        Spree::AgentTools::FeedbackReport.deliver_later(
          kind: 'stuck', source: 'detected', tool: call[:tool], client: agent_client,
          details: failure.except(:tool).merge(failures: STUCK_AFTER)
        )
      end

      def digest(principal, oauth_application_id, conversation)
        Digest::SHA256.hexdigest([principal.class.name, principal.id, oauth_application_id, conversation].join('/'))[0, 16]
      end

      def run_key
        "spree/agent_tools/failures/#{caller[:store_id]}/#{caller[:conversation]}"
      end

      def failure_key
        "spree/agent_tools/last_failure/#{caller[:store_id]}/#{caller[:conversation]}"
      end

      def client_key
        "spree/agent_tools/client/#{caller[:store_id]}/#{@client_owner}"
      end

      # Kept for feedback only, so failing to keep it leaves stuck detection be.
      def remember_failure(failure)
        Rails.cache.write(failure_key, failure, expires_in: STUCK_WINDOW) if failure
      rescue StandardError => e
        Rails.error.report(e, handled: true, source: 'spree.agent_tools')
      end

      def remembered_client
        Rails.cache.read(client_key)
      rescue StandardError => e
        Rails.error.report(e, handled: true, source: 'spree.agent_tools')
        nil
      end
    end
  end
end
