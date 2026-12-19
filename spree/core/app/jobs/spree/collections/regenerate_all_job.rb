module Spree
  module Collections
    # Rebuilds the rule-derived membership of every collection with rules.
    # Membership follows product changes through events; this catches the
    # changes that reached the database another way (a bulk import, a script,
    # a job that failed), so a collection is never wrong for longer than the
    # schedule. Scheduled by the host app, the same pattern as
    # Spree::StockReservations::ExpireJob.
    #
    # Continuable: the cursor is the last collection rebuilt.
    class RegenerateAllJob < ::Spree::BaseJob
      include ActiveJob::Continuable

      queue_as Spree.queues.collections

      def perform
        step :regenerate
      end

      private

      def regenerate(step)
        # A soft-deleted store's collections can't load their store.
        collections = Spree::Collection.automatic.where(store_id: Spree::Store.select(:id)).includes(:store)
        collections = collections.where(Spree::Collection.arel_table[:id].gt(step.cursor)) if step.cursor

        collections.find_each do |collection|
          Spree::Current.with_store(collection.store) { Spree::Collections::RegenerateProducts.call(collection: collection) }
          step.set!(collection.id)
        end
      end
    end
  end
end
