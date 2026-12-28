module Spree
  module Mcp
    # Counts the tool calls the Admin API's own rate limit does not see.
    #
    # A tool that dispatches to the Admin API is counted there, once per call
    # it makes. One that runs in this process, such as a report or a stock
    # change, reaches no limiter, so it counts here as one call against the
    # same limit.
    class RateLimit
      # @param cache_key [String] where the caller's API-wide count is kept
      # @param limit [Integer] calls allowed per window
      def initialize(cache_key, limit:)
        @cache_key = cache_key
        @limit = limit
      end

      # Runs a tool call, or refuses it when the limit is already reached.
      #
      # @param context [Spree::AgentTools::Context]
      # @return [Object] the block's result, or a refusal
      def count(context)
        return refusal if Rails.cache.read_counter(@cache_key).to_i >= @limit

        dispatched = context.dispatch_count
        begin
          yield
        ensure
          Rails.cache.increment(@cache_key, 1, expires_in: window.seconds) if context.dispatch_count == dispatched
        end
      end

      private

      def refusal
        { error: "Too many requests. Retry after #{window} seconds." }
      end

      def window
        Spree::Api::Config[:rate_limit_window]
      end
    end
  end
end
