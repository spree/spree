# A filter value such as "1e1000000000" is written into the query as a plain
# number, digit by digit, which takes all the memory there is. The limit is far
# above what a decimal column holds, and leaves room for a number custom field,
# which is stored as text and can be longer.
module Spree
  module RansackDecimalLimit
    LIMIT = BigDecimal('1e100')

    # @param decimal [BigDecimal, nil]
    # @return [BigDecimal, nil]
    def self.cap(decimal)
      return decimal unless decimal.is_a?(BigDecimal) && decimal.finite?

      decimal.clamp(-LIMIT, LIMIT).round(100)
    end

    def cast_to_decimal(value)
      RansackDecimalLimit.cap(super)
    end
  end
end

Ransack::Nodes::Value.prepend(Spree::RansackDecimalLimit)
