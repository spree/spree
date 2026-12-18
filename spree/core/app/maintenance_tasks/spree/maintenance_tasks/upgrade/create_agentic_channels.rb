module Spree
  module MaintenanceTasks
    module Upgrade
      # Gives every store the Agentic channel, its key and the default
      # channel's publications (docs/plans/6.2-store-mcp-and-ucp.md). A store
      # that already has the channel is skipped, so a second run finishes what
      # a first one left and never puts back what a merchant took off it.
      class CreateAgenticChannels < Spree::MaintenanceTask
        supports_dry_run

        def collection
          Spree::Store.order(:id)
        end

        def process(store)
          return tally(:skipped_channel_exists) if store.channels.exists?(code: Spree::Stores::Channels::AGENTIC_CHANNEL_CODE)
          return tally(:skipped_without_default_channel) if store.default_channel.nil?
          return tally(:would_create) if dry_run?

          Spree::Events.disable do
            store.transaction do
              Spree::Seeds::ApiKeys.agentic(store, Spree::Seeds::Channels.agentic(store))
            end
          end
          tally(:created)
        end
      end
    end
  end
end
