module Spree
  module Emails
    # `{% render %}` gives each partial a fresh, isolated context, and Liquid
    # does not carry strict mode into it.
    #
    # Inside a partial an argument the caller left out reads as empty, so
    # partials can take optional arguments; a misspelled field on an object
    # still raises under strict variables.
    class LiquidContext < Liquid::Context
      attr_accessor :optional_arguments

      def new_isolated_subcontext
        super.tap do |subcontext|
          subcontext.strict_variables = strict_variables
          subcontext.strict_filters = strict_filters
          subcontext.optional_arguments = true
        end
      end

      def find_variable(key, raise_on_not_found: true)
        super(key, raise_on_not_found: raise_on_not_found && !optional_arguments)
      end

      # Liquid's limits count rendered output and assignments, not the work
      # a filter does on its way there: `(1..3000000000) | join: 'aaaa'`
      # would build gigabytes before anything is written. Ranges are capped
      # where they are evaluated, and every filter call is charged its input's
      # size times its largest argument against the render's filter budget.
      MAX_RANGE_SIZE = 10_000
      # Filters that look up translations, time zones or currencies do the
      # same work however small their input, so each call costs this much.
      FILTER_CALL_COSTS = %w[date money money_with_currency t].index_with { 2_500 }.freeze

      def evaluate(object)
        value = super
        raise Liquid::MemoryError, "Ranges are limited to #{MAX_RANGE_SIZE} numbers" if value.is_a?(Range) && value.size.to_i > MAX_RANGE_SIZE

        value
      end

      # Filters that can only rearrange escaped text, never decode it into
      # markup. `url_decode` and the like are left out on purpose: turning
      # "%3Cb%3E" back into "<b>" must not produce trusted HTML.
      MARKUP_PRESERVING_FILTERS = %w[
        strip lstrip rstrip strip_newlines upcase downcase capitalize
        append prepend replace replace_first replace_last remove remove_first remove_last
        truncate truncatewords
      ].freeze

      # Captured text is already-escaped HTML. A filter from the list above
      # keeps it that way: plain string arguments are escaped going in, and the
      # result stays marked safe, so `{{ greeting | upcase }}` is not escaped a
      # second time when printed. Any other filter's result is escaped again.
      def invoke(method, *args)
        charge_filter(method, args)
        input = args.first
        return super unless registers[:escape_output] && input.is_a?(ActiveSupport::SafeBuffer)
        return super(method, input.to_str, *args.drop(1)) unless MARKUP_PRESERVING_FILTERS.include?(method.to_s)

        escaped = args.drop(1).map { |arg| arg.is_a?(String) ? ERB::Util.html_escape(arg) : arg }
        result = super(method, input, *escaped)
        result.is_a?(String) ? result.html_safe : result
      end

      private

      def charge_filter(method, args)
        return unless resource_limits.respond_to?(:increment_filter_score)

        input, *arguments = args
        work = weight(input) * (1 + arguments.map { |argument| weight(argument) }.max.to_i)
        resource_limits.increment_filter_score(work + FILTER_CALL_COSTS.fetch(method.to_s, 0))
      end

      # Roughly how many characters or items a filter may produce from a
      # value, so a chain of filters that multiplies text runs out of budget
      # before it runs out of memory.
      def weight(value)
        case value
        when String then value.bytesize
        when Integer then (value.bit_length / 3) + 1
        when BigDecimal then value.exponent.abs + value.precision
        when Range then value.size.to_i
        when Array then value.size + value.sum { |item| weight(item) }
        when Hash then value.size
        else 1
        end
      end
    end
  end
end
