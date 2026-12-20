module Spree
  module Channels
    # Publishes on a channel everything another channel of its store
    # publishes, with the same dates and without events. Queued when a store
    # gets its Agentic channel (docs/plans/6.2-store-mcp-and-ucp.md).
    class CopyPublicationsJob < ::Spree::BaseJob
      # Queued from inside the transaction that creates the channel.
      self.enqueue_after_transaction_commit = true

      # @param channel_id [Integer] the channel to publish on
      # @param source_id [Integer] the channel whose publications are copied
      def perform(channel_id, source_id)
        channel = Spree::Channel.find(channel_id)
        source = channel.store.channels.find(source_id)

        Spree::Current.with_store(channel.store) { channel.copy_publications_from(source) }
      end
    end
  end
end
