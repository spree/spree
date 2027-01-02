module Spree
  # A Global Trade Item Number: the number under a product's barcode (UPC,
  # EAN, JAN, ISBN-13, ITF-14), checked against what Google Merchant Center
  # accepts (https://support.google.com/merchants/answer/6324461).
  module Gtin
    LENGTHS = [8, 12, 13, 14].freeze

    # GS1 prefixes that never identify a product in trade: restricted
    # circulation (in-store codes such as weighed goods) and coupons. They
    # are read on the 13-digit form, where a UPC gains a leading zero and a
    # GTIN-14 loses its packaging indicator.
    RESTRICTED_PREFIXES = %w[2 02 04 05 98 99].freeze

    # A GTIN-8 has its own prefix space, where 2 marks restricted circulation.
    RESTRICTED_GTIN8_PREFIXES = %w[2].freeze

    module_function

    # @param value [String, Integer, nil]
    # @return [String, nil] the GTIN's digits without spaces or hyphens, or
    #   nil when the value is not a GTIN a product can be listed under
    def normalize(value)
      digits = value.to_s.delete(' -')
      return unless digits.match?(/\A\d+\z/) && LENGTHS.include?(digits.length)
      return unless check_digit(digits[0...-1]) == digits[-1].to_i
      return if restricted?(digits)

      digits
    end

    # @param value [String, Integer, nil]
    # @return [Boolean]
    def valid?(value)
      !normalize(value).nil?
    end

    # Weights 3 and 1 alternate, starting from the digit next to the check digit.
    def check_digit(digits)
      sum = digits.reverse.each_char.with_index.sum { |digit, index| digit.to_i * (index.even? ? 3 : 1) }
      (10 - (sum % 10)) % 10
    end
    private_class_method :check_digit

    # On the 13-digit form, GS1 keeps prefixes 0000000 to 0000099 for GTIN-8s,
    # so a GTIN-8 padded with zeros is judged by its last 8 digits.
    def restricted?(digits)
      thirteen_digits = digits.rjust(14, '0')[1..]
      return thirteen_digits[5..].start_with?(*RESTRICTED_GTIN8_PREFIXES) if thirteen_digits.start_with?('00000')

      thirteen_digits.start_with?(*RESTRICTED_PREFIXES)
    end
    private_class_method :restricted?
  end
end
