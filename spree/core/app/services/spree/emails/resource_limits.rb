module Spree
  module Emails
    # Liquid's render limits plus a budget for the work filters do (see
    # Spree::Emails::LiquidContext#invoke), shared by a template and every
    # partial it renders.
    class ResourceLimits < Liquid::ResourceLimits
      attr_reader :filter_score

      # @param limits [Hash] Liquid's limits, plus `filter_score_limit`
      def initialize(limits)
        @filter_score_limit = limits[:filter_score_limit]
        @filter_score = 0
        super
      end

      # Liquid charges a block by its node count, so a loop with an empty
      # body would repeat for free: every render of a block costs at least 1.
      def increment_render_score(amount)
        super([amount, 1].max)
      end

      def increment_filter_score(amount)
        @filter_score += amount
        raise_limits_reached if @filter_score_limit && @filter_score > @filter_score_limit
      end
    end
  end
end
