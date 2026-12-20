module Spree
  module Stores
    module Channels
      extend ActiveSupport::Concern

      included do
        has_many :channels, class_name: 'Spree::Channel', dependent: :destroy
        has_one :default_channel, -> { default }, class_name: 'Spree::Channel'
        # The channel agent orders land in (docs/plans/6.2-store-mcp-and-ucp.md).
        belongs_to :agentic_channel, class_name: 'Spree::Channel', optional: true, inverse_of: :agentic_store

        after_create :ensure_default_channel, :ensure_agentic_channel
      end

      # The key agents are given: the newest active publishable key that is
      # not server-side and is bound to the Agentic channel and to no other.
      # @return [Spree::ApiKey, nil]
      def agentic_api_key
        return if agentic_channel.nil?

        api_keys.active.publishable.bound_only_to(agentic_channel).where(server_side: false).order(created_at: :desc, id: :desc).first
      end

      def ensure_default_channel
        return if default_channel

        Spree::Events.disable do
          channels.create!(name: 'Online Store', code: Spree::Channel::DEFAULT_CODE)
        end
      end

      # Agents see what an anonymous shopper on the default channel sees: its
      # settings now, and everything it publishes, with the same dates, from a
      # background job. From then on the channel follows the default channel's
      # new products.
      # @return [Spree::Channel]
      def ensure_agentic_channel
        return agentic_channel if agentic_channel

        Spree::Events.disable do
          channel = channels.create!(name: 'Agentic', code: 'agentic', preferred_follow_default_channel: true,
                                     default_catalog_id: default_channel&.default_catalog_id,
                                     preferred_storefront_access: default_channel&.preferred_storefront_access,
                                     preferred_guest_checkout: default_channel&.preferred_guest_checkout)
          update_column(:agentic_channel_id, channel.id)
          Spree::Channels::CopyPublicationsJob.perform_later(channel.id, default_channel.id) if default_channel
          channel
        end
      end
    end
  end
end
