# frozen_string_literal: true

module Spree
  module Api
    module V3
      module Seller
        # A claim on one of this seller's orders.
        #
        # Built on the shared V3 serializer rather than the admin one, which
        # expands the order and the customer behind it.
        class ClaimSerializer < V3::ClaimSerializer
          without_formatted_money(:seller)

          # No guest price gating here, so the inherited money fields are always present.
          typelize refund_total: [:string, nullable: false]

          typelize memo: [:string, nullable: true]

          attributes :memo, created_at: :iso8601

          # What the list across orders shows, without expanding all of one.
          typelize order_number: :string,
                   currency: [:string, enum: Spree::Money::Rounding::CURRENCY_CODES, enum_type_name: 'CurrencyCode']
          attribute(:order_number) { |claim| claim.order.number }
          attribute(:currency) { |claim| claim.order.currency }

          many :claim_line_items,
               resource: proc { Spree.api.seller_claim_line_item_serializer },
               if: proc { expand?('claim_line_items') }

          one :reason, resource: proc { Spree.api.seller_reason_serializer }, if: proc { expand?('reason') }
        end
      end
    end
  end
end
