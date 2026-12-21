module Spree
  module AgentTools
    # Sends one piece of agent feedback to spreecloud.io
    # (see {Spree::AgentTools::FeedbackReport}). Never retried: losing a piece
    # of feedback costs little, and a retry would hold spreecloud.io's outage
    # in the queue.
    class ReportFeedbackJob < Spree::BaseJob
      # The agent's message is in the arguments, and a job's log line is not
      # the place for it.
      self.log_arguments = false

      def perform(attributes)
        Spree::AgentTools::FeedbackReport.deliver(**attributes.symbolize_keys)
      end
    end
  end
end
