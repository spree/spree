module Spree
  module Api
    module V3
      # A single tax charge (typed row) on a line item, fulfillment or fee —
      # or, after the sale, the tax a return, claim or exchange line, or a
      # return's delivery line, gives back (`credit`) or charges on an exchange's replacement.
      class TaxLineSerializer < BaseSerializer
        typelize label: :string, included: :boolean, credit: :boolean,
                 tax_rate_id: [:string, nullable: true], line_item_id: [:string, nullable: true],
                 fulfillment_id: [:string, nullable: true], fee_id: [:string, nullable: true],
                 return_line_item_id: [:string, nullable: true], claim_line_item_id: [:string, nullable: true],
                 exchange_line_item_id: [:string, nullable: true], return_delivery_line_id: [:string, nullable: true]

        attributes :label, :included, :credit

        rate_attributes :rate

        prefixed_id_attributes :tax_rate, :line_item, :fulfillment, :fee, :return_line_item, :claim_line_item,
                               :exchange_line_item, :return_delivery_line

        money_attributes :amount, :display_amount
      end
    end
  end
end
