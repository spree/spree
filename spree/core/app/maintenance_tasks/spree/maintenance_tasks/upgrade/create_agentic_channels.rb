module Spree
  module MaintenanceTasks
    module Upgrade
      # Gives every store the Agentic channel, its key and the default
      # channel's publications (docs/plans/6.2-store-mcp-and-ucp.md). A store
      # that already has the channel is skipped, so a second run finishes what
      # a first one left and never puts back what a merchant took off it.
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

        def copy_publications(model, from, to)
          reflection = model.reflect_on_association(model.publications_association)
          reflection.klass.where(channel_id: from.id).in_batches(of: 1_000) do |batch|
            to.insert_publications(model, batch.pluck(reflection.foreign_key, :published_at, :unpublished_at), publish_events: false)
          end
        end
      end
    end
  end
end
