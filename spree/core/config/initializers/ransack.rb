# A filter value such as "1e1000000000" is written into the query as a plain
# number, digit by digit, which takes all the memory there is. No decimal
# column holds anything near the limit, so a capped bound matches the same rows.
module Spree
  module RansackDecimalLimit
    LIMIT = BigDecimal('1e30')

    # @param decimal [BigDecimal, nil]
    # @return [BigDecimal, nil]
    def self.cap(decimal)
      return decimal unless decimal.is_a?(BigDecimal) && decimal.finite?

      decimal.clamp(-LIMIT, LIMIT).round(30)
    end

    def cast_to_decimal(value)
      RansackDecimalLimit.cap(super)
    end
  end
end

Ransack::Nodes::Value.prepend(Spree::RansackDecimalLimit)
