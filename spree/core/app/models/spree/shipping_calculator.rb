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
    # request, before the calculator replaces the one a saved method has.
    def assign_preferences(values, pointer: '/preferences')
      super

      failures = negative_amount_preferences.map do |name|
        { pointer: "/#{name}", message: errors.generate_message(:"preferred_#{name}", :greater_than_or_equal_to, count: 0) }
      end
      raise Spree::Preferences::InvalidPreferences.new(failures, prefix: pointer) if failures.any?
    end

    private

    def amounts_must_not_be_negative
      negative_amount_preferences.each { |name| errors.add(:"preferred_#{name}", :greater_than_or_equal_to, count: 0) }
    end

    def negative_amount_preferences
      self.class.preference_definitions.filter_map do |name, definition|
        amounts = if %i[money decimal].include?(definition[:type])
                    [get_preference(name)]
                  elsif definition[:values] == :money
                    get_preference(name).to_h.values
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
