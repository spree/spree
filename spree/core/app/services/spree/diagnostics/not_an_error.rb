module Spree
  class Diagnostics
    # Marks an exception that is reported to `Rails.error` so error trackers
    # see it, but that is not a fault in Spree: a signal about how something
    # is used, such as an agent that keeps failing. The diagnostics error log
    # leaves these out, so they never appear in a bug report.
    module NotAnError
    end
  end
end
