module Spree
  module CSV
    # Neutralizes CSV formula injection (CWE-1236 / OWASP "CSV Injection")
    # by prefixing cells that would otherwise be evaluated as a formula
    # when the exported file is opened in Excel, Google Sheets, LibreOffice,
    # or Numbers.
    #
    # The leading apostrophe is the OWASP-recommended marker — spreadsheets
    # render the cell as plain text without displaying the apostrophe.
    module FormulaSanitizer
      TRIGGERS = ["=", "+", "-", "@", "\t", "\r", "\n"].freeze
      # A negative amount ("-10.00") is a number, not a formula, so it stays
      # unquoted and spreadsheets can sum it.
      NEGATIVE_NUMBER = /\A-\d+(\.\d+)?\z/

      module_function

      # Numbers, booleans and nil pass through so spreadsheets keep their
      # type. Anything else is written as its `to_s`, so that is what gets
      # checked: a tag list, a money object or a date all become text.
      def cell(value)
        return value if value.nil? || value.is_a?(Numeric) || value == true || value == false

        value = value.to_s
        return value if value.empty?
        return value unless TRIGGERS.include?(value[0])
        return value if value.match?(NEGATIVE_NUMBER)

        "'#{value}"
      end

      def row(values)
        values.map { |v| cell(v) }
      end
    end
  end
end
