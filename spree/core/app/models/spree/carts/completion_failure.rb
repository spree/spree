module Spree
  module Carts
    # Why a Spree::Carts::Complete call failed, read off its result, so the
    # paths that complete a paid cart (the gateway webhook and the storefront)
    # agree on when no retry can place the order.
    class CompletionFailure
      # Failures no retry can change. The cart fails a checkout requirement
      # (emptied, no delivery method selected; out of stock alone is waited
      # out, see RECOVERABLE_REQUIREMENT_CODES), lost a batch coupon code it
      # was priced with, or its tax engine refused the sale.
      DETERMINISTIC_CODES = %w[validation_failed coupon_code_unavailable tax_calculation_refused].freeze

      # Checkout requirements a paid cart can meet later without being
      # changed: stock held by another cart's reservation comes back when
      # that reservation expires or the item is restocked.
      RECOVERABLE_REQUIREMENT_CODES = %w[out_of_stock].freeze

      # @param result [Spree::ServiceModule::Result] a failed Carts::Complete result
      def initialize(result)
        @result = result
      end

      # @return [String, nil] nil for a bare message, which reads as transient
      def code
        @result.error.code if @result.error.respond_to?(:code)
      end

      # @return [Boolean] whether no retry can complete the cart as it is
      def deterministic?
        code.in?(DETERMINISTIC_CODES)
      end

      # @return [Boolean] whether the cart fails only on stock that may come back
      def awaiting_stock?
        return false unless code == 'validation_failed'

        requirement_codes.any? && (requirement_codes - RECOVERABLE_REQUIREMENT_CODES).empty?
      end

      # @return [Boolean] whether the cart cannot complete now or later
      def blocked?
        deterministic? && !awaiting_stock?
      end

      # @return [Array<String>]
      def requirement_codes
        Array(details[:errors]).filter_map { |requirement| requirement[:code]&.to_s if requirement.is_a?(Hash) }
      end

      # @return [Hash] the failure's details, for a report
      def details
        value = @result.error.value if @result.error.respond_to?(:value)
        value.is_a?(Hash) ? value : {}
      end
    end
  end
end
