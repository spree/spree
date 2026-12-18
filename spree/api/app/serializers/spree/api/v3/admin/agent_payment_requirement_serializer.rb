module Spree
  module Api
    module V3
      module Admin
        # Something a payment method's provider still needs before AI agents
        # can pay with it.
        class AgentPaymentRequirementSerializer
          include Alba::Resource
          include Typelizer::DSL

          typelize code: [:string, comment: 'Stable code a client translates. Provider gems define their own.'],
                   status: [:string, enum: Spree::AgentPayments::Requirement::STATUSES, enum_type_name: 'AgentPaymentRequirementState',
                                     comment: 'Only unmet holds agent payments back. unknown is something the provider cannot check.'],
                   message: [:string, comment: 'Fallback text for a code the client has no words for'],
                   url: [:string, nullable: true, comment: 'Where the merchant fixes it']

          attributes :code, :status, :message, :url
        end
      end
    end
  end
end
