module Spree
  module Seeds
    # Seeds the gated Wholesale channel every store ships with by default —
    # the reference "blended DTC + B2B" setup: the default channel stays
    # public while wholesale requires login and forbids guest checkout.
    # See docs/plans/5.6-store-channel-context-and-key-binding.md.
    #
    # Also seeds the Agentic channel, where orders from shoppers' AI agents
    # land, following the default channel's products
    # (docs/plans/6.2-store-mcp-and-ucp.md).
    class Channels
      prepend Spree::ServiceModule::Base
      include StoreScoped

      WHOLESALE_CODE = 'wholesale'.freeze

      # Also called by the 6.1 to 6.2 upgrade step.
      # @param store [Spree::Store]
      # @return [Spree::Channel]
      def self.agentic(store)
        store.channels.find_or_create_by!(code: Spree::Stores::Channels::AGENTIC_CHANNEL_CODE) do |channel|
          channel.name = 'Agentic'
          channel.preferred_follow_default_channel = true
        end
      end

      private

      def seed(store)
        store.ensure_default_channel

        store.channels.find_or_create_by!(code: WHOLESALE_CODE) do |channel|
          channel.name = 'Wholesale'
          channel.preferred_storefront_access = 'login_required'
          channel.preferred_guest_checkout = false
        end

        self.class.agentic(store)
      end
    end
  end
end
