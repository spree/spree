module Spree
  module Mcp
    # Counts tool calls against the caller's Admin API limit.
    #
    # Each call is counted before it runs, so calls made at the same time
    # cannot share the last place. The first Admin API call a tool makes is
    # that same call and is not counted again; any further ones are counted by
    # the Admin API.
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
        return refusal if Rails.cache.increment(@cache_key, 1, expires_in: window.seconds).to_i > @limit

        context.next_dispatch_counted = true
        begin
          yield
        ensure
          context.next_dispatch_counted = false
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
