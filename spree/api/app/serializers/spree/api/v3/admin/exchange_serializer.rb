# frozen_string_literal: true

module Spree
  module Api
    module V3
      module Admin
        class ExchangeSerializer < V3::ExchangeSerializer
          without_formatted_money

          # Whether the customer may still withdraw it; staff may cancel more.
          _attributes.delete(:cancelable)

          # No guest price gating here, so the inherited money fields are always present.
          typelize price_difference: [:string, nullable: false]

          typelize memo: [:string, nullable: true],
                   metadata: 'Record<string, unknown>',
                   stock_location_id: [:string, nullable: true],
                   created_by_id: [:string, nullable: true],
                   created_by_type: [:string, nullable: true, enum: Spree::Actor::BUILT_IN_KINDS, enum_type_name: 'ActorKind']

          attributes :memo, :metadata, created_at: :iso8601, updated_at: :iso8601

          prefixed_id_attributes :stock_location

          actor_attributes :created_by

          many :exchange_line_items,
               resource: proc { Spree.api.admin_exchange_line_item_serializer },
               if: proc { expand?('exchange_line_items') }

          one :reason, resource: proc { Spree.api.admin_return_reason_serializer }, if: proc { expand?('reason') }
          one :order, resource: proc { Spree.api.admin_order_serializer }, if: proc { expand?('order') }
          one :stock_location, resource: proc { Spree.api.admin_stock_location_serializer }, if: proc { expand?('stock_location') }
          many :refunds, resource: proc { Spree.api.admin_refund_serializer }, if: proc { expand?('refunds') }

          expandable_custom_fields admin: true
        end
      end
    end
  end
end
