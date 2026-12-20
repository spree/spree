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
      AGENTIC_CODE = 'agentic'.freeze

      PUBLISHABLE_MODELS = [Spree::Product, Spree::Category, Spree::Collection].freeze

      # Creates the channel with what the default channel publishes and who
      # may see it there, so agents see what the online store shows and
      # whichever of the seeds and the 6.1 to 6.2 upgrade step reaches an
      # existing store first leaves it complete. The first copy sends no events.
      # @param store [Spree::Store]
      # @return [Spree::Channel, nil] nil when the store's Agentic channel is not active
      def self.agentic(store)
        return store.agentic_channel if store.agentic_channel_id

        default_channel = nil
        copied_ids = {}
        channel = store.transaction do
          # Locked, so its settings are read as they stand and a bulk publish
          # on it, which locks it too, waits for the copy.
          default_channel = store.default_channel&.lock!
          store.channels.create!(code: AGENTIC_CODE, name: 'Agentic', preferred_follow_default_channel: true,
                                 default_catalog_id: default_channel&.default_catalog_id,
                                 preferred_storefront_access: default_channel&.preferred_storefront_access,
                                 preferred_guest_checkout: default_channel&.preferred_guest_checkout).tap do |created|
            store.update!(agentic_channel: created)
            next unless default_channel

            PUBLISHABLE_MODELS.each { |model| copied_ids[model] = copy_publications(model, default_channel, created) }
          end
        end
        # A record published one at a time while the copy ran could not see
        # the uncommitted channel to follow it, so it is copied once the
        # channel is committed, with its event, as following would have sent.
        # Records the first copy handled are left out: one taken off the
        # channel since then stays off. Nothing is copied once the channel
        # has stopped following.
        if default_channel
          ActiveRecord.after_all_transactions_commit do
            channel.reload
            next unless channel.active? && channel.preferred_follow_default_channel

            copied_ids.each do |model, ids|
              copy_publications(model, default_channel, channel, except: ids, publish_events: true)
            end
          end
        end
        channel
      end

      # @return [Set<Integer>] the ids of the records the source channel publishes
      def self.copy_publications(model, from, to, except: Set.new, publish_events: false)
        reflection = model.reflect_on_association(model.publications_association)
        seen = Set.new
        reflection.klass.where(channel_id: from.id).in_batches(of: 1_000, use_ranges: true) do |batch|
          rows = batch.pluck(reflection.foreign_key, :published_at, :unpublished_at).reject { |row| except.include?(row.first) }
          seen.merge(rows.map(&:first))
          to.insert_publications(model, rows, publish_events: publish_events)
        end
        seen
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
