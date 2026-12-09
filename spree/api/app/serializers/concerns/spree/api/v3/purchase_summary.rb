module Spree
  module Api
    module V3
      # The money summary a cart, an order and a multi-seller purchase all
      # carry, declared once so a storefront renders any of them with one
      # component, and a fix to one is a fix to all three.
      #
      # Every amount is nulled for a guest the storefront hides prices from,
      # the payments' own included.
      module PurchaseSummary
        extend ActiveSupport::Concern

        included do
          typelize covered_by_store_credit: :boolean

          money_attributes :item_total, :display_item_total,
                           :discount_total, :display_discount_total,
                           :tax_total, :display_tax_total,
                           :included_tax_total, :display_included_tax_total,
                           :additional_tax_total, :display_additional_tax_total,
                           :delivery_total, :display_delivery_total,
                           :fee_total, :display_fee_total,
                           :gift_card_total, :display_gift_card_total,
                           :store_credit_total, :display_store_credit_total,
                           :total, :display_total,
                           :amount_due, :display_amount_due,
                           descriptions: {
                             item_total: 'The line items: each price times its quantity, before discounts, fees and delivery.',
                             discount_total: 'What promotions take off, as a negative amount. ' \
                                             'Manual discounts are not included: an order lists them in `manual_discounts`.',
                             tax_total: 'All tax, both included in prices and added on top.',
                             included_tax_total: 'Tax already included in the prices, as in a store whose prices are tax-inclusive.',
                             additional_tax_total: 'Tax added on top of the prices.',
                             delivery_total: 'What delivery costs, before delivery discounts.',
                             fee_total: 'Every fee charged, such as handling or a customs duty.',
                             gift_card_total: 'What a gift card pays.',
                             store_credit_total: 'What store credit pays, apart from gift cards.',
                             total: 'What the customer pays in all: items, delivery, fees and added tax, less discounts.',
                             amount_due: 'What is left to pay after payments and store credit.'
                           }

          attribute :covered_by_store_credit, &:covered_by_store_credit?

          # Only payments that count toward the purchase. A declined attempt
          # is kept as a failed payment for the merchant's reports, and a void
          # or invalid one paid for nothing; none of them is the shopper's to
          # see. The Admin API serializers declare their own payments.
          many :payments,
               proc { |payments| payments.reject { |payment| Spree::Payment::INVALID_STATUSES.include?(payment.status) } },
               resource: proc { Spree.api.payment_serializer }
        end
      end
    end
  end
end
