module Spree
  module ImportSchemas
    # The payment method is chosen on the import, never read from the file.
    # Brand, last digits and expiry are optional: the provider's answer is
    # what gets stored, and a stated value only has to agree with it.
    class SavedCards < Spree::ImportSchema
      FIELDS = [
        { name: 'email', label: 'Email', required: true },
        { name: 'customer_profile_id', label: 'Customer ID at the provider', required: true },
        { name: 'payment_profile_id', label: 'Card ID at the provider', required: true },
        { name: 'brand', label: 'Brand' },
        { name: 'last_digits', label: 'Last digits' },
        { name: 'month', label: 'Expiry month' },
        { name: 'year', label: 'Expiry year' },
        { name: 'default', label: 'Default' }
      ].freeze
    end
  end
end
