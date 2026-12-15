# frozen_string_literal: true

module Spree
  module Api
    module V3
      module Admin
        class ReturnSerializer < V3::ReturnSerializer
          include Concerns::ExternalReferencesAttribute

          without_formatted_money

          typelize memo: [:string, nullable: true],
                   metadata: 'Record<string, unknown>',
                   stock_location_id: [:string, nullable: true],
                   created_by_id: [:string, nullable: true],
                   created_by_type: [:string, nullable: true, enum: Spree::Actor::BUILT_IN_KINDS, enum_type_name: 'ActorKind'],
                   refund_total: [:string, nullable: false],
                   refund_tax_total: [:string, nullable: false],
                   delivery_refund_total: [:string, nullable: false]

          attributes :memo, :metadata, created_at: :iso8601, updated_at: :iso8601

          prefixed_id_attributes :stock_location

          actor_attributes :created_by

          money_attributes :refunded_total, :refundable_total
          # What the refund dialog offers for delivery: the most that may go
          # back, and what should once the whole order has come back.
          money_attributes :delivery_refundable_total, :suggested_delivery_refund
          typelize delivery_refundable_total: [:string, nullable: false],
                   suggested_delivery_refund: [:string, nullable: false]
          typelize refunded_total: [:string, nullable: false],
                   refundable_total: [:string, nullable: false]

          many :return_line_items,
               resource: proc { Spree.api.admin_return_line_item_serializer },
               if: proc { expand?('return_line_items') }

          one :reason, resource: proc { Spree.api.admin_return_reason_serializer }, if: proc { expand?('reason') }
          one :order, resource: proc { Spree.api.admin_order_serializer }, if: proc { expand?('order') }
          one :stock_location, resource: proc { Spree.api.admin_stock_location_serializer }, if: proc { expand?('stock_location') }
          many :refunds, resource: proc { Spree.api.admin_refund_serializer }, if: proc { expand?('refunds') }

          # Paperwork the provider produced beside the label: a cross-border
          # return is declared like any other export.
          typelize({ kind: :string, url: :string }, multi: true)
          attribute :documents do |return_record|
            return_record.provider.documents(return_record).map(&:as_json)
          end

          # The prepaid label for the parcel coming back, refunded ones
          # included — the postage history of the return.
          many :shipping_labels, key: :labels, resource: proc { Spree.api.admin_shipping_label_serializer }

          # Where the inbound parcel is, as the carrier last reported it.
          many :deliveries, resource: proc { Spree.api.admin_delivery_serializer }

          expandable_custom_fields admin: true
        end
      end
    end
  end
end
