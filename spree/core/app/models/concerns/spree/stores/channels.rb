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

      # The store-wide publishable key a storefront is given. Bound to no
      # channel, so a request can name its channel
      # (docs/plans/5.6-store-channel-context-and-key-binding.md).
      # @return [Spree::ApiKey]
      def ensure_publishable_api_key
        api_keys.active.publishable.find_by(channel_id: nil) ||
          api_keys.create!(name: Spree::ApiKey.free_name(self, 'Default'), key_type: 'publishable', skip_admin_notification: true)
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
      # background job. From then on merchants choose its products themselves.
      # @return [Spree::Channel]
      def ensure_agentic_channel
        return agentic_channel if agentic_channel

        Spree::Events.disable do
          transaction do
            channel = channels.create!(name: 'Agentic', code: free_agentic_channel_code,
                                       default_catalog_id: default_channel&.default_catalog_id,
                                       preferred_storefront_access: default_channel&.preferred_storefront_access,
                                       preferred_guest_checkout: default_channel&.preferred_guest_checkout)
            update_column(:agentic_channel_id, channel.id)
            # Not server-side: it is published, and a server-side key lets its holder name the buyer's address.
            channel.ensure_publishable_api_key(server_side: false)
            Spree::Channels::CopyPublicationsJob.perform_later(channel.id, default_channel.id) if default_channel
            channel
          end
        end
      end

      private

      # `agentic`, or `agentic-2` and so on when one of the store's channels has it.
      def free_agentic_channel_code
        taken = channels.pluck(:code).to_set
        (1..).lazy.map { |n| n == 1 ? 'agentic' : "agentic-#{n}" }.find { |code| taken.exclude?(code) }
      end
    end
  end
end
