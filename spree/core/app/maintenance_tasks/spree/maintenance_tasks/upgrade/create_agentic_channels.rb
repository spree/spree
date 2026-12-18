module Spree
  module MaintenanceTasks
    module Upgrade
      # Orders from shoppers' AI agents land in a channel of their own from
      # Spree 6.2 (docs/plans/6.2-store-mcp-and-ucp.md). New stores get it from
      # the seeds. This gives every existing store the Agentic channel, the
      # publishable key agents are given, and every product, category and
      # collection its default channel publishes, with the same dates. Nobody
      # is told: the copies send no events.
      #
      # One transaction per store. A store that already has the channel is
      # skipped, so a second run finishes the stores a first one left and
      # never puts back what a merchant took off the channel.
      class CreateAgenticChannels < Spree::MaintenanceTask
        supports_dry_run

        PUBLISHABLE_MODELS = [Spree::Product, Spree::Category, Spree::Collection].freeze

        def collection
          Spree::Store.order(:id)
        end

        def process(store)
          return tally(:skipped_channel_exists) if store.channels.exists?(code: Spree::Stores::Channels::AGENTIC_CHANNEL_CODE)
          return tally(:skipped_without_default_channel) if store.default_channel.nil?
          return tally(:would_create) if dry_run?

          Spree::Events.disable do
            store.transaction do
              channel = Spree::Seeds::Channels.agentic(store)
              Spree::Seeds::ApiKeys.agentic(store, channel)
              PUBLISHABLE_MODELS.each { |model| copy_publications(model, store.default_channel, channel) }
            end
          end
          tally(:created)
        end

        private

        # Grouped by window, since one bulk publish takes one pair of dates.
        def copy_publications(model, from, to)
          reflection = model.reflect_on_association(model.publications_association)
          reflection.klass.where(channel_id: from.id).
            pluck(reflection.foreign_key, :published_at, :unpublished_at).
            group_by { |_, published_at, unpublished_at| [published_at, unpublished_at] }.
            each do |(published_at, unpublished_at), rows|
              rows.map(&:first).each_slice(1_000) do |ids|
                to.publish_records(model, ids, published_at: published_at, unpublished_at: unpublished_at, publish_events: false)
              end
            end
        end
      end
    end
  end
end
