module Spree
  module AgentTools
    # Reported to `Rails.error`, never raised, when an agent cannot make
    # progress: it said so through `send_feedback`, or its tool calls kept
    # failing. A tool an agent keeps getting wrong usually has a description
    # or a refusal that does not say enough.
    class AgentStuck < StandardError
      include Spree::Diagnostics::NotAnError
    end
  end
end
