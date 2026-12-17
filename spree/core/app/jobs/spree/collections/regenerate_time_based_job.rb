module Spree
  module Collections
    # Re-evaluates automatic collections whose rules are time-relative (e.g. AvailableOn),
    # which event-driven regeneration can't keep fresh. Scheduled by the host app
    # (sidekiq-cron / solid_queue recurring), the same pattern as Spree::StockReservations::ExpireJob.
    class RegenerateTimeBasedJob < ::Spree::BaseJob
      queue_as Spree.queues.collections

      def perform
        types = Rails.application.config.spree.time_based_collection_rules.map(&:to_s)

        time_based = Spree::Collection.automatic.
                     where(store_id: Spree::Store.select(:id)).
                     where(id: Spree::CollectionRule.where(type: types).select(:collection_id))

        each_store_of(time_based) do |collections|
          collections.find_each { |collection| regenerate(collection) }
        end
      end

      private

      # One sweep serves every store, so a collection that cannot regenerate
      # is reported and skipped rather than leaving every store after it
      # unswept until the next run fails the same way. Infrastructure errors
      # still fail the job, so BaseJob's retry_on picks them up.
      def regenerate(collection)
        Spree::Collections::RegenerateProducts.call(collection: collection)
      rescue *TRANSIENT_ERRORS
        raise
      rescue StandardError => e
        Rails.error.report(e, handled: true, context: { collection_id: collection.id, store_id: collection.store_id },
                              source: 'spree.core')
      end
    end
  end
end
