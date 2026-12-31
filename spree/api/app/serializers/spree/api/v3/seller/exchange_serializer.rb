# frozen_string_literal: true

module Spree
  module Api
    module V3
      module Seller
        # An exchange on one of this seller's orders.
        #
        # Built on the shared V3 serializer rather than the admin one, which
        # expands the order and the customer behind it.
        class ExchangeSerializer < V3::ExchangeSerializer
          without_formatted_money(:seller)

          # No guest price gating here, so the inherited money fields are always present.
          typelize price_difference: [:string, nullable: false]

          typelize memo: [:string, nullable: true],
                   stock_location_id: [:string, nullable: true]

          attributes :memo, created_at: :iso8601

          # What the list across orders shows, without expanding all of one.
          typelize order_number: :string,
                   currency: [:string, enum: Spree::Money::Rounding::CURRENCY_CODES, enum_type_name: 'CurrencyCode']
          attribute(:order_number) { |exchange| exchange.order.number }
          attribute(:currency) { |exchange| exchange.order.currency }

          prefixed_id_attributes :stock_location

          many :exchange_line_items,
               resource: proc { Spree.api.seller_exchange_line_item_serializer },
               if: proc { expand?('exchange_line_items') }

          one :reason, resource: proc { Spree.api.seller_reason_serializer }, if: proc { expand?('reason') }
        end
      end
    end
  end
end
