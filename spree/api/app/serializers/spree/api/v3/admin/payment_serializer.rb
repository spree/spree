module Spree
  module Api
    module V3
      module Admin
        class PaymentSerializer < V3::PaymentSerializer
          include Concerns::ExternalReferencesAttribute

          without_formatted_money

          # The Admin API has no guest gating — money fields inherited from the
          # store serializer are always present, so override their nullability.
          typelize amount: [:string, nullable: false]

          typelize metadata: 'Record<string, unknown>',
                   order_id: [:string, nullable: true],
                   avs_response: [:string, nullable: true],
                   cvv_response_code: [:string, nullable: true],
                   cvv_response_message: [:string, nullable: true],
                   gateway_dashboard_payment_url: [:string, nullable: true],
                   avs_risky: [:boolean, comment: 'Whether the card issuer reported that the billing address did not match.'],
                   cvv_risky: [:boolean, comment: 'Whether the card issuer reported that the security code did not match.'],
                   can_void: [:boolean, comment: 'Whether the payment can be voided now, as decided by its payment method.'],
                   can_capture: [:boolean, comment: 'Whether the payment can be captured now, as decided by its payment method.'],
                   can_authorize: [:boolean, comment: 'Whether the payment can be authorized on its saved payment source now, ' \
                                                      'with no buyer present: it has never been authorized.'],
                   requested_action: [:string, nullable: true,
                                               comment: 'What the payment provider is still answering for a `requested` payment: ' \
                                                        '`capture` or `void`. Null otherwise.'],
                   failure_kind: [:string, nullable: true, enum: Spree::PaymentResponse::FAILURE_KINDS.map(&:to_s),
                                           enum_type_name: 'PaymentFailureKind',
                                           comment: 'Why the last authorization or charge failed, as precisely as the payment provider ' \
                                                    'said. Each reason belongs to one category, which a provider gives when it knows ' \
                                                    'no more: `declined` (a later attempt may pass), `action_required` (the customer must ' \
                                                    'authenticate), `incorrect_details` (the customer must correct their card details), ' \
                                                    '`source_invalid` (the payment source can no longer be charged), `fraud_suspected` ' \
                                                    '(never retried automatically) or `processing_error` (the provider or the payment ' \
                                                    'setup failed). Null when it did not fail, failed at capture, or failed before ' \
                                                    'reasons were recorded.'],
                   failure_category: [:string, nullable: true, enum: Spree::PaymentResponse::FAILURE_CATEGORIES.map(&:to_s),
                                               enum_type_name: 'PaymentFailureCategory',
                                               comment: 'The category `failure_kind` belongs to, or `failure_kind` itself when ' \
                                                        'it is one. Null when `failure_kind` is.']

          attributes :metadata, :avs_response, :cvv_response_code, :cvv_response_message,
                     :gateway_dashboard_payment_url, :requested_action, :failure_kind,
                     created_at: :iso8601, updated_at: :iso8601

          attribute(:avs_risky, &:is_avs_risky?)
          attribute(:cvv_risky, &:is_cvv_risky?)
          attribute(:can_void, &:can_void?)
          attribute(:can_capture, &:can_capture?)
          attribute(:can_authorize, &:can_authorize?)
          attribute(:failure_category, &:failure_category)

          money_attributes :captured_amount
          typelize captured_amount: [:string, nullable: false]

          typelize refundable_amount: [:string, comment: 'What can still be refunded: the amount less offsets and ' \
                                                         'every refund that has not failed. Zero unless the payment is completed.']
          attribute :refundable_amount do |payment|
            left = payment.completed? ? [payment.credit_allowed, 0].max : 0
            Spree::Money::Rounding.format(left, payment.currency)
          end

          prefixed_id_attributes :order

          # Override inherited associations to use admin serializers
          one :payment_method, resource: proc { Spree.api.admin_payment_method_serializer }, if: proc { expand?('payment_method') }

          attribute :source do |payment|
            next nil if payment.source.blank?

            serializer = case payment.source_type
                         when 'Spree::CreditCard'
                           Spree.api.admin_credit_card_serializer
                         when 'Spree::StoreCredit'
                           Spree.api.admin_store_credit_serializer
                         else
                           Spree.api.admin_payment_source_serializer
                         end

            serializer.new(payment.source, params: nested_params('source')).to_h
          end

          many :capture_events,
               resource: proc { Spree.api.admin_payment_capture_event_serializer },
               if: proc { expand?('capture_events') }

          one :order,
              resource: proc { Spree.api.admin_order_serializer },
              if: proc { expand?('order') }

          many :refunds,
               resource: proc { Spree.api.admin_refund_serializer },
               if: proc { expand?('refunds') }

          # How a payment made against an order group is shared between the
          # orders in it; empty on a payment made against a single order.
          many :payment_splits,
               resource: proc { Spree.api.admin_payment_split_serializer },
               if: proc { expand?('payment_splits') }

          expandable_custom_fields admin: true
        end
      end
    end
  end
end
