module Spree
  module AgentTools
    # Reported to `Rails.error`, never raised, when the Admin API request a
    # tool made answered with a server error. The tool hands the model a
    # refusal it cannot correct, and the exception itself is reported by that
    # request, without saying which agent or tool caused it. This report says
    # so, and carries the inner request's id to find the exception by.
    #
    # Left out of the diagnostics error log, which already holds the
    # exception itself.
    class DispatchFailed < StandardError
      include Spree::Diagnostics::NotAnError
    end
  end
end
