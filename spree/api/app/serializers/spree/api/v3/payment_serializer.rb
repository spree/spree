module Spree
  module Api
    module V3
      class PaymentSerializer < BaseSerializer
        typelize status: [:string, enum: Spree::Payment.statuses, enum_type_name: 'PaymentStatus',
                                   comment: '`requested` means the payment provider accepted a capture or void and has not answered yet. ' \
                                            'Extensions may add statuses.'],
                 payment_method_id: :string, response_code: [:string, nullable: true], number: :string,
                 source_type: [:string, nullable: true, enum: %w[credit_card store_credit payment_source], enum_type_name: 'PaymentSourceType'],
                 source_id: [:string, nullable: true], source: 'CreditCard | StoreCredit | PaymentSource | null',
                 general_failure_kind: [:string, nullable: true, enum: Spree::PaymentResponse::GENERAL_FAILURE_KINDS.map(&:to_s),
                                                 enum_type_name: 'PaymentGeneralFailureKind',
                                                 comment: 'Why the payment failed, and so what the customer can do: `declined` (try ' \
                                                          'again later or pay another way), `action_required` (authenticate), ' \
                                                          '`incorrect_details` (correct the card details), `source_invalid` ' \
                                                          '(pay another way) or `processing_error` (not the customer\'s fault). ' \
                                                          'A payment refused as suspected fraud reads `declined`, except in a ' \
                                                          'webhook payload, which names it `fraud_suspected`. Null unless the ' \
                                                          'payment is failed, or when no reason was recorded.']

        prefixed_id_attributes :payment_method

        attributes :response_code, :number, :status

        # A webhook goes to the merchant's own systems, which need to tell a
        # suspected fraud apart: it must never be retried automatically.
        attribute(:general_failure_kind) { |payment| payment.reported_failure_kind(hide_fraud: !params[:event_payload]) }

        # Nulled for gated (prices_hidden) guests so a payment can't leak the
        # amount the cart/order totals already withhold.
        money_attributes :amount, :display_amount

        attribute :source_type do |payment|
          case payment.source_type
          when 'Spree::CreditCard'
            'credit_card'
          when 'Spree::StoreCredit'
            'store_credit'
          when nil
            nil
          else
            'payment_source'
          end
        end

        prefixed_id_attributes :source

        attribute :source do |payment|
          next nil if payment.source.blank?

          serializer = case payment.source_type
                       when 'Spree::CreditCard'
                         Spree.api.credit_card_serializer
                       when 'Spree::StoreCredit'
                         Spree.api.store_credit_serializer
                       else
                         Spree.api.payment_source_serializer
                       end

          serializer.new(payment.source, params: nested_params('source')).to_h
        end

        one :payment_method, resource: proc { Spree.api.payment_method_serializer }

        expandable_custom_fields
      end
    end
  end
end
