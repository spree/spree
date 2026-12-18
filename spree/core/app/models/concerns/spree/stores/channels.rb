module Spree
  module Stores
    module Channels
      extend ActiveSupport::Concern

      # The channel agent orders land in. Created by the seeds and the 6.1 to
      # 6.2 upgrade step, never at boot (docs/plans/6.2-store-mcp-and-ucp.md).
      AGENTIC_CHANNEL_CODE = 'agentic'.freeze

      included do
        has_many :channels, class_name: 'Spree::Channel', dependent: :destroy
        has_one :default_channel, -> { default }, class_name: 'Spree::Channel'

        after_create :ensure_default_channel
      end

      # @return [Spree::Channel, nil] the Agentic channel, when it is active
      def agentic_channel
        channels.active.find_by(code: AGENTIC_CHANNEL_CODE)
      end

      # The key agents are given: the newest active publishable key that is
      # not server-side and is bound to the Agentic channel and to no other.
      # @return [Spree::ApiKey, nil]
      def agentic_api_key
        channel = agentic_channel
        return if channel.nil?

        api_keys.active.publishable.bound_only_to(channel).where(server_side: false).order(created_at: :desc, id: :desc).first
      end

      def ensure_default_channel
        return if default_channel

        Spree::Events.disable do
          channels.create!(name: 'Online Store', code: Spree::Channel::DEFAULT_CODE)
        end
      end
    end
  end
end
