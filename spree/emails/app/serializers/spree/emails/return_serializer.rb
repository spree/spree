module Spree
  module Emails
    class ReturnSerializer < Spree::Api::V3::ReturnSerializer
      _attributes.delete(:custom_fields)

      without_display_money

      typelize refunded_total: :string

      # What was actually paid back — not the Store API's refund_total, which
      # is the figure the return was expected to refund, nor a refund the
      # provider has yet to confirm.
      attribute :refunded_total do |return_record|
        Spree::Money::Rounding.format(return_record.confirmed_refunded_total, return_record.currency)
      end

      many :returned_items,
           source: proc { return_line_items.select { |item| item.line_item && item.credited_quantity.positive? } },
           resource: Spree::Emails::ReturnedItemSerializer
    end
  end
end
