module Spree
  module Collections
    # Re-evaluates automatic collections whose rules are time-relative (e.g. AvailableOn),
    # which event-driven regeneration can't keep fresh. Scheduled by the host app
    # (sidekiq-cron / solid_queue recurring), the same pattern as Spree::StockReservations::ExpireJob.
    class RegenerateTimeBasedJob < ::Spree::BaseJob
      queue_as Spree.queues.collections

      # Errors BaseJob retries end the sweep at once, so its retry runs it again.
      RETRIED_ERRORS = (TRANSIENT_ERRORS + [ActiveRecord::RecordNotFound]).freeze

      def perform
        types = Rails.application.config.spree.time_based_collection_rules.map(&:to_s)

        time_based = Spree::Collection.automatic.
                     where(store_id: Spree::Store.select(:id)).
                     where(id: Spree::CollectionRule.where(type: types).select(:collection_id))

        failures = []
        begin
          each_store_of(time_based) do |collections|
            collections.find_each do |collection|
              regenerate(collection)
            rescue *RETRIED_ERRORS
              raise
            rescue StandardError => e
              failures << [collection, e]
            end
          end
        rescue StandardError
          # Raised by a collection BaseJob retries, or while loading stores or
          # collections. Either way the sweep stops here, and a rerun may find
          # the failed collections up to date and skip what they missed, so
          # their failures are reported now, as unhandled.
          report(failures, handled: false)
          raise
        end
        fail_with(failures) if failures.any?
      end

      private

      def regenerate(collection)
        Spree::Collections::RegenerateProducts.call(collection: collection)
      end

      # One sweep serves every store, so a collection that cannot regenerate
      # does not stop the collections after it. The job still fails once the
      # others are done, raising the first error, so a broken collection reads
      # as a failed job and not a quiet success. Any other failures are
      # reported alongside it.
      def fail_with(failures)
        report(failures.drop(1), handled: true)
        raise failures.first.last
      end

      def report(failures, handled:)
        failures.each do |collection, error|
          Rails.error.report(error, handled: handled, source: 'spree.core',
                                    context: { collection_id: collection.id, store_id: collection.store_id })
        end
      end
    end
  end
end
