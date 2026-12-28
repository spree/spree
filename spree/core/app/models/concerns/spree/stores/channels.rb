module Spree
  module Stores
    module Channels
      extend ActiveSupport::Concern

      included do
        has_many :channels, class_name: 'Spree::Channel', dependent: :destroy
        has_one :default_channel, -> { default }, class_name: 'Spree::Channel'

        after_create :ensure_default_channel
      end

      # The store-wide publishable key a storefront is given. Bound to no
      # channel, so a request can name its channel
      # (docs/plans/5.6-store-channel-context-and-key-binding.md).
      # @return [Spree::ApiKey]
      def ensure_publishable_api_key
        api_keys.active.publishable.find_by(channel_id: nil) ||
          api_keys.create!(name: Spree::ApiKey.free_name(self, 'Default'), key_type: 'publishable', skip_admin_notification: true)
      end

      def ensure_default_channel
        return if default_channel

        # Not through +channels+: the new store's save would save the channel
        # again, outside the block, and announce it.
        Spree::Events.disable do
          Spree::Channel.create!(store: self, name: 'Online Store', code: Spree::Channel::DEFAULT_CODE)
        end
      end
    end
  end
end
