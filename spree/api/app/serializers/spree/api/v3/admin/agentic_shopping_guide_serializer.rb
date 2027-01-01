module Spree
  module Api
    module V3
      module Admin
        # The agentic shopping guide (Spree::Api::AgenticShoppingGuide). A
        # computed value rather than a record, so it carries no id.
        class AgenticShoppingGuideSerializer < V3::BaseSerializer
          typelize agent_address: [:string, nullable: true, comment: "Where shoppers' AI agents reach the store. Null without a storefront URL."],
                   checked_at: [:string, nullable: true, comment: 'When the storefront was last asked. Null without a storefront URL.']

          _attributes.delete(:id)

          attributes :agent_address, checked_at: :iso8601

          many :steps, resource: proc { Spree.api.admin_agentic_shopping_step_serializer }
          many :payment_methods, resource: proc { Spree.api.admin_agentic_shopping_payment_method_serializer }
        end
      end
    end
  end
end
