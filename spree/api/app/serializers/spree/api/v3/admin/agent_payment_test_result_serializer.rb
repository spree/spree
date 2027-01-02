module Spree
  module Api
    module V3
      module Admin
        # The outcome of a test payment for AI agents, run in the provider's test mode.
        class AgentPaymentTestResultSerializer
          include Alba::Resource
          include Typelizer::DSL

          typelize succeeded: :boolean,
                   error_message: [:string, nullable: true, comment: 'What the provider answered when the test payment failed']

          attribute :succeeded, &:succeeded?
          attribute :error_message, &:error_message
        end
      end
    end
  end
end
