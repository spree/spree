module Spree
  module Purchase
    # The shopping agent behind a purchase, shared by Spree::Cart and
    # Spree::Order. Only the server sets these columns, when the cart is
    # created, from what the store MCP endpoint passes to the Store API inside
    # the request; the order copies them at completion. They decide where an
    # agent's order updates are sent, so they are never request parameters
    # and never `metadata`, which any client holding the cart can write
    # (docs/plans/6.2-store-mcp-and-ucp.md).
    module Agent
      extend ActiveSupport::Concern

      # The Rack environment keys the store MCP endpoint fills. A request from
      # outside cannot set them: its headers arrive as `HTTP_*`.
      RACK_ENV_KEYS = {
        agent_user_agent: 'spree.agent.user_agent',
        agent_profile_url: 'spree.agent.profile_url',
        agent_verified: 'spree.agent.verified'
      }.freeze

      # Copied from the cart to the orders it becomes.
      COLUMNS = %w[agent_user_agent agent_profile_url agent_verified agent_handed_off_at].freeze

      COLUMN_LIMIT = 255

      PRODUCT_TOKEN = /[!#$%&'*+\-.^_`|~0-9A-Za-z]+/

      included do
        attr_readonly :agent_user_agent, :agent_profile_url, :agent_verified
      end

      class_methods do
        # @param env [Hash] a Rack environment
        # @return [Hash] the agent columns the environment carries, empty for
        #   a request the store MCP endpoint did not dispatch
        def agent_attributes_from(env)
          # Cut like every other user agent column. An address that would not
          # fit is dropped rather than cut, since a cut one points elsewhere.
          user_agent = env[RACK_ENV_KEYS[:agent_user_agent]].presence&.truncate(COLUMN_LIMIT)
          profile_url = env[RACK_ENV_KEYS[:agent_profile_url]].presence
          profile_url = nil if profile_url.to_s.length > COLUMN_LIMIT
          return {} if user_agent.nil? && profile_url.nil?

          { agent_user_agent: user_agent, agent_profile_url: profile_url, agent_verified: env[RACK_ENV_KEYS[:agent_verified]] == true }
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
