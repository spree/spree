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
      # @param client [String, nil] the client's own name, such as `Claude`
      # @param oauth_application_id [String, nil] the prefixed id of the client's registration
      # @param conversation [String, nil] what tells one conversation from
      #   another, when the adapter knows; it is stored only as a digest
      # @param request_id [String, nil] the request the call arrived on
      def initialize(context, surface:, client: nil, oauth_application_id: nil, conversation: nil, request_id: nil)
        @context = context
        @caller = {
          surface: surface,
          store_id: context.store.prefixed_id,
          principal_id: context.principal.try(:prefixed_id),
          client: client.to_s.squish.truncate(100).presence,
          oauth_application_id: oauth_application_id,
          conversation: digest(context.principal, oauth_application_id, conversation),
          request_id: request_id
        }.compact
      end

      # @return [Hash] who is calling, for every event and report
      attr_reader :caller

      # Runs the block and collects the server errors of the Admin API
      # requests it makes. The subscriber is process-wide, so failures of
      # calls running at the same time in other threads are left out.
      #
      # @return [Array(Object, Array<Hash>)] the block's result and the failures
      def watch_dispatches(&)
        failures = []
        owner = ActiveSupport::IsolatedExecutionState.context
        collect = lambda do |*, payload|
          next unless ActiveSupport::IsolatedExecutionState.context.equal?(owner)

          failures << payload.slice(:method, :path, :status, :request_id) if payload[:status].to_i >= SERVER_ERROR
        end

        result = ActiveSupport::Notifications.subscribed(collect, 'dispatch.spree_agent_tools', &)
        [result, failures]
      end

      # @param tool [String, nil]
      # @param intent [String, nil]
      # @param outcome [String] `ok`, `refused` or `error`
      # @param error_type [String, nil] why it failed, when it did
      # @param duration [Float] seconds
      # @param server_errors [Array<Hash>] from {#watch_dispatches}
      # @return [void]
      def record(tool:, intent:, outcome:, duration:, error_type: nil, server_errors: [])
        if server_errors.any?
          outcome = 'error'
          error_type = 'server_error'
        end
        call = { tool: tool.to_s.presence, intent: intent, outcome: outcome, error_type: error_type,
                 duration_ms: (duration * 1000).round(1) }.compact

        Rails.event.notify('spree.agent_tools.tool_call', caller.merge(call))
        server_errors.each { |failure| report_server_error(call, failure) }
        track(call)
      rescue StandardError => e
        Rails.error.report(e, handled: true, source: 'spree.agent_tools')
      end

      private

      def report_server_error(call, failure)
        Rails.error.report(
          Spree::AgentTools::DispatchFailed.new("Admin API answered #{failure[:status]} to an agent tool"),
          handled: true, severity: :error, source: 'spree.agent_tools',
          context: caller.merge(tool: call[:tool], dispatch: failure.merge(path: route_of(failure[:path]))).compact
        )
      end

      # A tool puts what the agent named a record by into the path when it
      # cannot resolve it, and that may be a customer's email. Only the
      # route's own words and prefixed ids go to the error tracker.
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
      def track(call)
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
        report_stuck(call) if count == STUCK_AFTER
      end

      # The tool and the reason travel as context, not in the error's text,
      # so an error tracker groups every stuck agent together.
      def report_stuck(call)
        details = caller.merge(tool: call[:tool], error_type: call[:error_type] || call[:outcome], intent: call[:intent]).compact

        Rails.error.report(Spree::AgentTools::AgentStuck.new("Agent's last #{STUCK_AFTER} tool calls failed"),
                           handled: true, severity: :warning, source: 'spree.agent_tools', context: details.except(:intent))
        Rails.event.notify('spree.agent_tools.agent_stuck', details)
        Spree::AgentTools::FeedbackReport.deliver_later(kind: 'stuck', tool: call[:tool], source: 'detected')
      end

      def digest(principal, oauth_application_id, conversation)
        Digest::SHA256.hexdigest([principal.class.name, principal.id, oauth_application_id, conversation].join('/'))[0, 16]
      end

      def run_key
        "spree/agent_tools/failures/#{caller[:store_id]}/#{caller[:conversation]}"
      end
    end
  end
end
