module Spree
  module ImportSchemas
    # The columns Spree's own gift card export writes, plus the card's id in
    # the system it came from.
    class GiftCards < Spree::ImportSchema
      FIELDS = [
        { name: 'code', label: 'Code' },
        { name: 'amount', label: 'Amount', required: true },
        { name: 'amount_used', label: 'Amount Used' },
        { name: 'amount_remaining', label: 'Amount Remaining' },
        { name: 'currency', label: 'Currency', required: true },
        { name: 'status', label: 'Status' },
        { name: 'expires_at', label: 'Expires At' },
        { name: 'customer_email', label: 'Customer Email' },
        { name: 'source_id', label: 'Source ID' }
      ].freeze
    end
  end
end
