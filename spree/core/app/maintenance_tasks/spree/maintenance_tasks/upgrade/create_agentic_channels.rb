module Spree
  module MaintenanceTasks
    module Upgrade
      # Gives every store the Agentic channel, its key and the default
      # channel's publications (docs/plans/6.2-store-mcp-and-ucp.md). A store
      # that already has the channel is skipped, so a product a merchant took
      # off it never comes back.
      class CreateAgenticChannels < Spree::MaintenanceTask
        supports_dry_run

        def collection
          Spree::Store.order(:id)
        end

        def process(store)
          return tally(:skipped_channel_exists) if store.agentic_channel
          return tally(:skipped_without_default_channel) if store.default_channel.nil?
          return tally(:would_create) if dry_run?

          Spree::Events.disable do
            store.transaction do
              store.ensure_agentic_channel
              Spree::Seeds::ApiKeys.agentic(store)
            end
          end
          tally(:created)
        end
      end
    end
  end
end
