module Spree
  class ShippingCalculator < Calculator
    # A delivery price is an amount the customer pays, so no setting a price
    # is worked out from may be below zero.
    validate :amounts_must_not_be_negative

    def compute_shipment(_shipment)
      raise NotImplementedError, "Please implement 'compute_shipment(shipment)' in your calculator: #{self.class.name}"
    end

    def compute_package(_package)
      raise NotImplementedError, "Please implement 'compute_package(package)' in your calculator: #{self.class.name}"
    end

    def available?(_package)
      true
    end

    # Whether this calculator can quote the given currency. Amount-based
    # calculators override via Calculator::CurrencyAmounts; percent and
    # per-weight math is currency-agnostic and quotes anything.
    def supports_currency?(_currency)
      true
    end

    # Refuses an amount below zero as it is sent, naming its place in the
    # request, before any of what was sent is written.
    def assign_preferences(values, pointer: '/preferences')
      sent = (values.respond_to?(:to_unsafe_h) ? values.to_unsafe_h : values.to_h).stringify_keys
      failures = negative_amount_preferences(sent).map do |name|
        { pointer: "/#{name}", message: errors.generate_message(:"preferred_#{name}", :greater_than_or_equal_to, count: 0) }
      end
      raise Spree::Preferences::InvalidPreferences.new(failures, prefix: pointer) if failures.any?

      super
    end

    private

    def amounts_must_not_be_negative
      negative_amount_preferences.each { |name| errors.add(:"preferred_#{name}", :greater_than_or_equal_to, count: 0) }
    end

    # @param sent [Hash, nil] values a client sent, by name; the stored ones when nil
    def negative_amount_preferences(sent = nil)
      self.class.preference_definitions.filter_map do |name, definition|
        value = sent ? sent[name.to_s] : get_preference(name)
        amounts = if %i[money decimal].include?(definition[:type])
                    [value]
                  elsif definition[:values] == :money
                    value.is_a?(Hash) ? value.values : []
                  else
                    []
                  end
        name if amounts.any? { |amount| BigDecimal(amount.to_s, exception: false)&.negative? }
      end
    end

    def total(content_items)
      content_items.sum(&:amount)
    end
  end
end
