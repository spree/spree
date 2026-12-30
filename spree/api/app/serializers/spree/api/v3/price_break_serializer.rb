module Spree
  module Api
    module V3
      # What a company buyer pays per unit from a quantity up. Serializes a
      # {Spree::PriceBreak}, which is resolved rather than stored, so it
      # carries no id.
      class PriceBreakSerializer < BaseSerializer
        _attributes.delete(:id)

        typelize min_quantity: [:number, comment: 'The smallest quantity on one cart line that gets this price.'],
                 currency: [:string, enum: Spree::Money::Rounding::CURRENCY_CODES, enum_type_name: 'CurrencyCode']

        attributes :min_quantity, :currency

        money_attributes :amount, unit_price: true
        typelize amount: [:string, nullable: false, comment: 'The price of one unit.']
      end
    end
  end
end
