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

      PUBLISHABLE_MODELS = [Spree::Product, Spree::Category, Spree::Collection].freeze

      # Creates the channel with everything the default channel publishes, so
      # whichever of the seeds and the 6.1 to 6.2 upgrade step reaches an
      # existing store first leaves it complete. The copies send no events.
      # @param store [Spree::Store]
      # @return [Spree::Channel]
      def self.agentic(store)
        code = Spree::Stores::Channels::AGENTIC_CHANNEL_CODE
        store.channels.find_by(code: code) || store.transaction do
          channel = store.channels.create!(code: code, name: 'Agentic', preferred_follow_default_channel: true)
          default_channel = store.default_channel
          PUBLISHABLE_MODELS.each { |model| copy_publications(model, default_channel, channel) } if default_channel
          channel
        end
      end

      def self.copy_publications(model, from, to)
        reflection = model.reflect_on_association(model.publications_association)
        reflection.klass.where(channel_id: from.id).in_batches(of: 1_000) do |batch|
          to.insert_publications(model, batch.pluck(reflection.foreign_key, :published_at, :unpublished_at), publish_events: false)
        end
      end
      private_class_method :copy_publications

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
