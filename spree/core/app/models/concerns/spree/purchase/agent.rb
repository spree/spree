module Spree
  module Purchase
    # The shopping agent behind a purchase, shared by Spree::Cart and
    # Spree::Order. Set once, when the cart is created, from the
    # `X-Spree-Agent-*` headers the Store API reads only from a server-side
    # key; the order copies them at completion. They decide where an agent's
    # order updates are sent, so they are never request parameters and never
    # `metadata`, which any client holding the cart can write
    # (docs/plans/6.2-store-mcp-and-ucp.md).
    module Agent
      extend ActiveSupport::Concern

      # Set when the cart is created, and never changed after.
      ATTRIBUTES = %i[agent_user_agent agent_profile_url agent_verified].freeze

      # Copied from the cart to the orders it becomes.
      COLUMNS = %w[agent_user_agent agent_profile_url agent_verified agent_handed_off_at].freeze

      COLUMN_LIMIT = 255

      PRODUCT_TOKEN = /[!#$%&'*+\-.^_`|~0-9A-Za-z]+/

      included do
        attr_readonly(*ATTRIBUTES)
      end

      class_methods do
        # @param user_agent [String, nil] the agent's own user agent
        # @param profile_url [String, nil] the agent's profile address
        # @param verified [Boolean, String, nil] whether its call's signature
        #   was verified; only `true` or `"true"` counts
        # @return [Hash] the agent columns to create a cart with, empty when
        #   no agent was named
        def agent_attributes_from(user_agent:, profile_url:, verified:)
          # Cut like every other user agent column. An address that would not
          # fit is dropped rather than cut, since a cut one points elsewhere.
          user_agent = user_agent.presence&.truncate(COLUMN_LIMIT)
          profile_url = profile_url.presence
          profile_url = nil if profile_url.to_s.length > COLUMN_LIMIT
          return {} if user_agent.nil? && profile_url.nil?

          # A signature proves the profile address and nothing else, so without
          # one an agent naming itself in its user agent is not verified.
          { agent_user_agent: user_agent, agent_profile_url: profile_url, agent_verified: profile_url.present? && verified.to_s == 'true' }
        end
      end

      # @return [Boolean] whether a shopping agent created this purchase
      def agent?
        agent_user_agent.present? || agent_profile_url.present?
      end

      # The agent's name as it states it: the host of its profile address,
      # else the product name in its user agent.
      #
      # @return [String, nil]
      def agent_name
        agent_profile_host || agent_product_name
      end

      private

      def agent_profile_host
        URI.parse(agent_profile_url.to_s).host.presence
      rescue URI::InvalidURIError
        nil
      end

      # The first product in the user agent. A browser-style one
      # (`Mozilla/5.0 (compatible; ExampleBot/1.0)`) names its product in the
      # `compatible` comment instead.
      def agent_product_name
        user_agent = agent_user_agent.to_s
        user_agent[/\(compatible;\s*(#{PRODUCT_TOKEN})/o, 1] || user_agent[/\A\s*(#{PRODUCT_TOKEN})/o, 1]
      end
    end
  end
end
