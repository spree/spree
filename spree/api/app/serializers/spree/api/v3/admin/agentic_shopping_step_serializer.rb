module Spree
  module Api
    module V3
      module Admin
        # One step of the agentic shopping guide.
        class AgenticShoppingStepSerializer
          include Alba::Resource
          include Typelizer::DSL

          typelize key: [:string, enum: Spree::Api::AgenticShoppingGuide::STEPS],
                   status: [:string, enum: Spree::Api::AgenticShoppingGuide::STATUSES, enum_type_name: 'AgenticShoppingStatus']

          attributes :key, :status

          # Only what is missing.
          many :requirements, resource: proc { Spree.api.admin_agent_payment_requirement_serializer }
        end
      end
    end
  end
end
