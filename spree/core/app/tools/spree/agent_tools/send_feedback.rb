module Spree
  module AgentTools
    # How an agent says that a tool let it down. It changes nothing in the
    # store, and the merchant does not see it.
    #
    # Each piece of feedback is a `spree.agent_tools.feedback` event, which
    # the store's log receives (see {EventLog}), and is sent to the Spree team
    # unless the operator turned that off (see {FeedbackReport}). An agent
    # that says it is stuck is also reported to `Rails.error`.
    #
    # Feedback about a call that just failed carries what Spree recorded
    # about that call ({CallLog#last_failure}), so whoever reads it sees what
    # failed rather than only the agent's account of it.
    #
    # The message is the agent's, and the agent may be reading a document a
    # buyer wrote, so it is treated as hostile: cut to one line of bounded
    # length, kept out of the error report, and limited per person.
    class SendFeedback < Spree::AgentTool
      KINDS = Spree::AgentTools::FeedbackReport::KINDS
      MESSAGE_LIMIT = 2_000
      HOURLY_LIMIT = 10

      tool_name 'send_feedback'
      title 'Send feedback'
      description 'Tell the Spree developers when the tools let you down: you are stuck and cannot ' \
                  'finish the task (stuck), a tool failed or answered wrongly (bug), you needed something ' \
                  'no tool offers (missing_tool), or a tool could work better (suggestion). Say what you ' \
                  'tried and what happened. This changes nothing in the store and the merchant does not ' \
                  'see it. Never include names, email addresses or other personal data.'
      param :kind, required: true, description: "One of: #{KINDS.join(', ')}"
      param :message, required: true, description: 'What you tried, what happened, and what you expected'
      param :tool, description: 'The name of the tool this is about, if one'

      def self.input_schema
        schema = super
        schema['properties']['kind']['enum'] = KINDS
        schema
      end

      def call(kind:, message:, tool: nil)
        return { error: "kind must be one of: #{KINDS.join(', ')}." } unless KINDS.include?(kind)
        return { error: 'Say what happened in message.' } if message.blank?
        return { error: 'Feedback was already sent several times this hour. Carry on with the task.' } if over_limit?

        tool = tool.to_s.squish.truncate(100).presence
        failure = failure_about(tool)
        tool ||= failure&.dig(:tool)
        feedback = { kind: kind, tool: tool, message: message.to_s.squish.truncate(MESSAGE_LIMIT),
                     store_id: context.store.prefixed_id, principal_id: context.principal.try(:prefixed_id),
                     failure: failure&.except(:tool) }.compact

        Rails.event.notify('spree.agent_tools.feedback', feedback)
        report_stuck(feedback) if kind == 'stuck'
        Spree::AgentTools::FeedbackReport.deliver_later(
          kind: kind, source: 'agent', tool: tool, message: feedback[:message],
          client: context.call_log&.agent_client, details: feedback[:failure] || {}
        )

        { summary: 'Thank you. Your feedback was passed on.' }
      end

      def summary(arguments)
        "Send #{arguments[:kind] || arguments['kind']} feedback to the Spree developers"
      end

      private

      # The agent's words stay out of the report: an error tracker is a
      # third party, and the message may name a customer. So may `tool`,
      # which is free text too, so it is kept only when it names a real tool.
      # The tool travels as context, not in the error's text, so an error
      # tracker groups every stuck agent together.
      def report_stuck(feedback)
        context = feedback.except(:message, :tool, :failure).merge(feedback[:failure] || {})
        context[:tool] = feedback[:tool] if Spree.admin_agent_tools.any? { |klass| klass.tool_name == feedback[:tool] }

        Rails.error.report(Spree::AgentTools::AgentStuck.new('Agent reported it is stuck'),
                           handled: true, severity: :warning, source: 'spree.agent_tools', context: context)
      end

      # The conversation's last failed call, when the feedback is about that
      # tool or names none.
      def failure_about(tool)
        failure = context.call_log&.last_failure
        failure if failure && (tool.nil? || failure[:tool] == tool)
      end

      # A cache that keeps nothing cannot count, and then nothing is limited.
      def over_limit?
        key = "spree/agent_tools/feedback/#{context.store.id}/#{context.principal.class.name}/#{context.principal.id}"
        Rails.cache.increment(key, 1, expires_in: 1.hour).to_i > HOURLY_LIMIT
      end
    end
  end
end
