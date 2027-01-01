# A filter value such as "1e1000000000" is written into the query as a plain
# number, digit by digit, which takes all the memory there is. The limit is far
# above what a decimal column holds, and leaves room for a number custom field,
# which is stored as text and can be longer. Rounded away from zero, so a tiny
# bound does not become zero.
module Spree
  module RansackDecimalLimit
    LIMIT = BigDecimal('1e1000')

    # @param decimal [BigDecimal, nil]
    # @return [BigDecimal, nil]
    def self.cap(decimal)
      return decimal unless decimal.is_a?(BigDecimal) && decimal.finite?

      decimal.clamp(-LIMIT, LIMIT).round(1000, :up)
    end

    def cast_to_decimal(value)
      RansackDecimalLimit.cap(super)
    end
  end
end

Ransack::Nodes::Value.prepend(Spree::RansackDecimalLimit)
