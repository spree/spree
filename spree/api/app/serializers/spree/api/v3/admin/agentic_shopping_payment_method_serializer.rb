module Spree
  module Api
    module V3
      module Admin
        # A payment method the storefront offers, and its setup for AI agents.
        class AgenticShoppingPaymentMethodSerializer
          include Alba::Resource
          include Typelizer::DSL

          typelize id: :string,
                   name: :string,
                   type: [:string, comment: 'Payment method type, for example stripe'],
                   status: [:string, enum: Spree::Api::AgenticShoppingGuide::STATUSES, enum_type_name: 'AgenticShoppingStatus',
                                     comment: 'done once every requirement is met and agent payments are on. optional when agents ' \
                                              'cannot pay with the method: buyers finish on the storefront checkout.'],
                   agent_payments_supported: :boolean,
                   agent_payments_enabled: :boolean

          attribute(:id) { |setup| setup.payment_method.prefixed_id }
          attribute(:name) { |setup| setup.payment_method.name }
          attribute(:type) { |setup| setup.payment_method.class.api_type }
          attribute :status, &:status
          attribute(:agent_payments_supported) { |setup| setup.payment_method.agent_payments_supported? }
          attribute(:agent_payments_enabled) { |setup| setup.payment_method.agent_payments_enabled? }

          # Everything the provider reports, met or not.
          many :requirements, resource: proc { Spree.api.admin_agent_payment_requirement_serializer }
        end
      end
    end
  end
end
