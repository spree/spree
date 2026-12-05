module Spree
  module Api
    module V3
      module Admin
        class PaymentSourceSerializer < V3::PaymentSourceSerializer
          typelize metadata: 'Record<string, unknown>',
                   payment_method_id: [:string, nullable: true, comment: 'The payment method the source was saved with.']

          attributes :metadata,
                     created_at: :iso8601, updated_at: :iso8601

          prefixed_id_attributes :payment_method

          one :payment_method,
              resource: proc { Spree.api.admin_payment_method_serializer },
              if: proc { expand?('payment_method') }

          expandable_custom_fields admin: true
        end
      end
    end
  end
end
