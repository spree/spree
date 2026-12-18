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

      # Creates the channel with what the default channel publishes and who
      # may see it there, so agents see what the online store shows and
      # whichever of the seeds and the 6.1 to 6.2 upgrade step reaches an
      # existing store first leaves it complete. The copies send no events.
      # @param store [Spree::Store]
      # @return [Spree::Channel]
      def self.agentic(store)
        code = Spree::Stores::Channels::AGENTIC_CHANNEL_CODE
        existing = store.channels.find_by(code: code)
        return existing if existing

        default_channel = store.default_channel
        started_at = Time.current
        channel = store.transaction do
          store.channels.create!(code: code, name: 'Agentic', preferred_follow_default_channel: true,
                                 default_catalog_id: default_channel&.default_catalog_id,
                                 preferred_storefront_access: default_channel&.preferred_storefront_access,
                                 preferred_guest_checkout: default_channel&.preferred_guest_checkout).tap do |created|
            PUBLISHABLE_MODELS.each { |model| copy_publications(model, default_channel, created) } if default_channel
          end
        end
        # A product published while the copy ran could not see the uncommitted channel to follow it.
        if default_channel
          ActiveRecord.after_all_transactions_commit do
            copy_publications(Spree::Product, default_channel, channel, since: started_at)
          end
        end
        channel
      end

      def self.copy_publications(model, from, to, since: nil)
        reflection = model.reflect_on_association(model.publications_association)
        publications = reflection.klass.where(channel_id: from.id)
        publications = publications.where(created_at: since..) if since
        publications.in_batches(of: 1_000) do |batch|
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
