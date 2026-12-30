# frozen_string_literal: true

module Spree
  module Api
    module V3
      # Customer-facing view of a return. No timestamps, no internal notes,
      # no staff attribution — see the serializer rules in spree/AGENTS.md.
      class ReturnSerializer < BaseSerializer
        typelize number: :string,
                 status: [:string, enum: Spree::Return.statuses, enum_type_name: 'ReturnStatus'],
                 order_id: [:string, nullable: true],
                 reason_id: [:string, nullable: true],
                 approved_at: [:string, nullable: true],
                 received_at: [:string, nullable: true],
                 refunded_at: [:string, nullable: true],
                 canceled_at: [:string, nullable: true],
                 cancelable: :boolean, label_available: :boolean,
                 tracking: [:string, nullable: true], tracking_url: [:string, nullable: true]

        attributes :number, :status

        # Whether the customer may still withdraw the request: only before the
        # merchant has acted on it.
        attribute :cancelable, &:requested?

        # Whether a prepaid label is waiting to be downloaded from the label
        # endpoint. The label row stays off the wire — its cost and provider
        # ids are merchant data.
        attribute :label_available, &:label_available?

        # Where the parcel coming back is, as the carrier last reported it.
        attribute :tracking do |return_record|
          return_record.latest_delivery&.tracking_number
        end

        attribute :tracking_url do |return_record|
          return_record.latest_delivery&.resolved_tracking_url
        end

        prefixed_id_attributes :order, :reason

        money_attributes :refund_total, :display_refund_total
        # The tax inside refund_total.
        money_attributes :refund_tax_total, :display_refund_tax_total

        attribute :approved_at do |return_record|
          return_record.approved_at&.iso8601
        end

        attribute :received_at do |return_record|
          return_record.received_at&.iso8601
        end

        attribute :refunded_at do |return_record|
          return_record.refunded_at&.iso8601
        end

        attribute :canceled_at do |return_record|
          return_record.canceled_at&.iso8601
        end

        one :reason, resource: proc { Spree.api.return_reason_serializer }, if: proc { expand?('reason') }

        # The order it belongs to — always present on webhook payloads, so a
        # storefront sending its own emails can address the customer.
        one :order, resource: proc { Spree.api.order_serializer }, if: proc { expand?('order') }

        many :return_line_items,
             resource: proc { Spree.api.return_line_item_serializer },
             if: proc { expand?('return_line_items') }

        expandable_custom_fields
      end
    end
  end
end
