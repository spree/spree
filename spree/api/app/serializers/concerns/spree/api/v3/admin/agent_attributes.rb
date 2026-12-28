module Spree
  module Api
    module V3
      module Admin
        # The shopping agent behind a cart or an order, as the cart recorded it
        # when it was created (docs/plans/6.2-store-mcp-and-ucp.md).
        module AgentAttributes
          extend ActiveSupport::Concern

          included do
            typelize agent_name: [:string, nullable: true, comment: "The agent's name: its profile's host, or else the product in its user agent"],
                     agent_user_agent: [:string, nullable: true, comment: 'The user agent the agent sent when it created the cart'],
                     agent_profile_url: [:string, nullable: true, comment: "The address of the agent's Universal Commerce Protocol profile"],
                     agent_verified: [:boolean, comment: 'Whether the call that created the cart was signed and its signature verified'],
                     agent_handed_off_at: [:string, nullable: true, comment: "When the buyer took the cart over in the store's checkout"]

            attributes :agent_name, :agent_user_agent, :agent_profile_url, :agent_verified, agent_handed_off_at: :iso8601
          end
        end
      end
    end
  end
end
