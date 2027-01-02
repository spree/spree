module Spree
  module Collections
    # The one place rule-derived membership is written. Brings a collection's
    # rule rows up to date: rows the rules no longer match are removed and
    # newly matched products are appended. Hand-picked rows are never
    # touched, and an excluded product is never matched. Surviving rows keep
    # their order, so a manual sort covers rule-derived and hand-picked
    # products alike.
    #
    # Only the difference is read: a run that changes nothing costs two
    # queries and writes nothing.
    class RegenerateProducts
      prepend ::Spree::ServiceModule::Base

      INSERT_BATCH_SIZE = 1_000

      # @param collection [Spree::Collection]
      # @param product_ids [Array<Integer>, nil] only these products, when a
      #   change to them is what prompted the run; nil for the whole collection
      # @return [Spree::ServiceModule::Base::Result]
      def call(collection:, product_ids: nil)
        return if collection.nil?
        return if collection.destroyed?
        # The store was soft-deleted after this run was scheduled. A collection
        # whose last rule is gone still has its rule rows removed below.
        return if collection.automatic? && collection.store.nil?

        collection.claim_unknown_membership_sources!
        memberships = Spree::ProductCollection.where(collection_id: collection.id)
        considered = product_ids ? memberships.where(product_id: product_ids) : memberships
        excluded = collection.exclusions.select(:product_id)
        matching = collection.products_matching_rules(**{ product_ids: product_ids }.compact).where.not(id: excluded)

        stale_ids = considered.where.not(source: 'manual').where.not(product_id: matching.reselect(:id)).ids
        new_product_ids = matching.where.not(id: memberships.select(:product_id)).ids.uniq
        return success(collection) if stale_ids.empty? && new_product_ids.empty?

        removed = []
        # Counters and touches commit with the membership, so a run that fails
        # rolls back whole and its retry sees the same changes again.
        ApplicationRecord.transaction do
          removed = remove(memberships, stale_ids)
          # Read again: a product excluded since the difference was taken stays out.
          new_product_ids -= collection.exclusions.where(product_id: new_product_ids).pluck(:product_id)
          append(collection, memberships, new_product_ids)
          # No lock on the collection: every other writer takes a membership
          # row first and the collection after, and taking them the other way
          # round here would deadlock with it. Renumbering closes the gaps a
          # removal left and settles positions two runs handed out at once.
          Spree::ProductCollection.repack_positions(collection.id)
          refresh(collection, removed.map(&:product_id) + new_product_ids)
        end

        changed_product_ids = removed.map(&:product_id) + new_product_ids
        # Not a product whose store was deleted: indexing would fall back to the
        # default store's index. One with no store yet (before the upgrade
        # backfill) is still reindexed.
        changed = Spree::Product.where(id: changed_product_ids)
        changed.where(store_id: nil).or(changed.where(store_id: Spree::Store.select(:id))).find_each(&:enqueue_search_index)
        publish_events(removed, 'deleted')
        publish_events(memberships.where(product_id: new_product_ids), 'created') if new_product_ids.any?
        success(collection)
      end

      private

      # Read again under lock: a row hand-picked since the difference was
      # taken stays. Returns the deleted rows, held for their events.
      def remove(memberships, stale_ids)
        return [] if stale_ids.empty?

        removed = memberships.where(id: stale_ids).where.not(source: 'manual').order(:id).lock.to_a
        Spree::ProductCollection.where(id: removed.map(&:id)).delete_all
        removed
      end

      def append(collection, memberships, product_ids)
        return if product_ids.empty?

        position = memberships.maximum(:position).to_i
        now = Time.current

        product_ids.each_slice(INSERT_BATCH_SIZE) do |batch|
          Spree::ProductCollection.insert_all(
            batch.map do |product_id|
              {
                collection_id: collection.id, product_id: product_id, source: 'rule',
                position: (position += 1), created_at: now, updated_at: now
              }
            end
          )
        end
      end

      # Bulk writes skip the counter caches and touches, so they happen here.
      def refresh(collection, changed_product_ids)
        Spree::Collection.reset_counters(collection.id, :product_collections)
        Spree::Collection.where(id: collection.id).touch_all
        return if changed_product_ids.empty?

        Spree::Product.reset_counters_in_bulk(changed_product_ids, :product_collections)
        Spree::Product.where(id: changed_product_ids).touch_all
      end

      def publish_events(memberships, action)
        memberships = memberships.to_a
        return if memberships.empty?

        ActiveRecord::Associations::Preloader.new(records: memberships, associations: { product: :store }).call
        memberships.each { |membership| membership.publish_event("product_collection.#{action}") }
      end
    end
  end
end
