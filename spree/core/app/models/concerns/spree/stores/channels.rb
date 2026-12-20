module Spree
  module Stores
    module Channels
      extend ActiveSupport::Concern

      included do
        has_many :channels, class_name: 'Spree::Channel', dependent: :destroy
        has_one :default_channel, -> { default }, class_name: 'Spree::Channel'
        # The channel agent orders land in. Set by the
        # seeds and the 6.1 to 6.2 upgrade step, never at boot
        # (docs/plans/6.2-store-mcp-and-ucp.md).
        belongs_to :agentic_channel, class_name: 'Spree::Channel', optional: true, inverse_of: :agentic_store

        after_create :ensure_default_channel
        validate :agentic_channel_belongs_to_store, if: :agentic_channel_id_changed?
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

      private

      def agentic_channel_belongs_to_store
        return if agentic_channel_id.nil? || channels.exists?(id: agentic_channel_id)

        errors.add(:agentic_channel, :invalid)
      end
    end
  end
end
