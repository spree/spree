module Spree
  module Api
    module V3
      module Admin
        # One change to a placed order, as the preview and the change set
        # itself both take it.
        class OrderChangeActionRequestSchema < Spree::Api::V3::RequestSchema
          attribute :kind, :string,
                    required: true,
                    choices: Spree::OrderChangeAction::ITEM_KINDS + Spree::OrderChangeAction::DISCOUNT_KINDS +
                             Spree::OrderChangeAction::FEE_KINDS,
                    open: true,
                    example: 'update_item',
                    description: '`add_item` takes `variant_id` and `quantity`; `update_item` takes `line_item_id` and the new `quantity`; ' \
                                 '`remove_item` takes `line_item_id`. `add_discount` takes `label` and `value`, with `value_type` and ' \
                                 '`line_item_id` optional; `update_discount` takes `discount_id` and a new `label` or `amount`; ' \
                                 '`remove_discount` takes `discount_id`. `add_fee` takes `label` and `amount`, with `fee_kind` and one of ' \
                                 '`line_item_id` or `fulfillment_id` optional; `update_fee` takes `fee_id` and a new `label`, `amount` or ' \
                                 '`fee_kind`; `remove_fee` takes `fee_id`.'
          attribute :line_item_id, :id,
                    description: 'A line item of this order. For `add_discount`, the line the discount applies to; ' \
                                 'omitted, it is spread across the lines. For `add_fee`, the line the fee is for.'
          attribute :fulfillment_id, :id,
                    description: 'A fulfillment of this order, for `add_fee`. With no line item or fulfillment, the fee is for the whole order.'
          attribute :variant_id, :id, description: 'A variant of this store, for `add_item`.'
          attribute :quantity, :integer, example: 2
          attribute :discount_id, :id, description: 'A manual discount of this order, for `update_discount` and `remove_discount`.'
          attribute :fee_id, :id, description: 'A fee of this order, for `update_fee` and `remove_fee`.'
          attribute :fee_kind, :string,
                    choices: Spree::Fee::KINDS,
                    open: true,
                    example: 'gift_wrap',
                    description: 'What sort of charge the fee is, for `add_fee` and `update_fee`. A new fee defaults to `surcharge`.'
          attribute :label, :string,
                    example: 'Customer appeasement',
                    description: 'The discount or fee name, for `add_discount`, `update_discount`, `add_fee` and `update_fee`.'
          attribute :value, :decimal,
                    example: '10.00',
                    description: 'For `add_discount`: an amount in the order currency for a `flat` discount, ' \
                                 'or a percentage for a `percent` one.'
          attribute :value_type, :string, choices: %w[flat percent], description: 'For `add_discount`. Defaults to `flat`.'
          attribute :amount, :decimal,
                    example: '-5.00',
                    description: "In the order currency. For `update_discount`: the row's new amount, zero or less. " \
                                 'For `add_fee` and `update_fee`: what the fee charges, zero or more.'
        end
      end
    end
  end
end
