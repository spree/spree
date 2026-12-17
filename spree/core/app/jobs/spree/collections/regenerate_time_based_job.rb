module Spree
  module Collections
    # Re-evaluates automatic collections whose rules are time-relative (e.g. AvailableOn),
    # which event-driven regeneration can't keep fresh. Scheduled by the host app
    # (sidekiq-cron / solid_queue recurring), the same pattern as Spree::StockReservations::ExpireJob.
    class RegenerateTimeBasedJob < ::Spree::BaseJob
      # Raised once the sweep is done when any collection failed to regenerate.
      class CollectionsFailed < StandardError; end

      queue_as Spree.queues.collections

      # Errors BaseJob retries end the sweep at once, so its retry runs it again.
      RETRIED_ERRORS = (TRANSIENT_ERRORS + [ActiveRecord::RecordNotFound]).freeze

      def perform
        types = Rails.application.config.spree.time_based_collection_rules.map(&:to_s)

        time_based = Spree::Collection.automatic.
                     where(store_id: Spree::Store.select(:id)).
                     where(id: Spree::CollectionRule.where(type: types).select(:collection_id))

        failed_ids = []
        each_store_of(time_based) do |collections|
          collections.find_each do |collection|
            Spree::Collections::RegenerateProducts.call(collection: collection)
          rescue *RETRIED_ERRORS
            raise
          rescue StandardError => e
            # Reported at once, with the collection: a rerun may find it up to
            # date and skip the search update or events it missed, so this is
            # the only record of which collection needs repair.
            Rails.error.report(e, handled: false, source: 'spree.core',
                                  context: { collection_id: collection.id, store_id: collection.store_id })
            failed_ids << collection.id
          end
        end

        # One sweep serves every store, so a failing collection does not stop
        # the ones after it, but the job still fails rather than reading as a
        # success.
        raise CollectionsFailed, "Collections #{failed_ids.join(', ')} failed to regenerate" if failed_ids.any?
      end
    end
  end
end
