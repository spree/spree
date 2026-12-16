module Spree
  module Imports
    # Raised by a row processor to leave a row alone on purpose, such as a
    # record that already exists while "Update existing records" is off. The
    # row ends `skipped`, with the message as its reason.
    class RowSkipped < StandardError; end
  end
end
