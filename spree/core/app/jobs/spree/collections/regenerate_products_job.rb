module Spree
  module Collections
    class RegenerateProductsJob < ::Spree::BaseJob
      queue_as Spree.queues.collections

      def perform(collection_id)
        collection = Spree::Collection.find_by(id: collection_id)
        return if collection.nil?

        # In the collection's own store, even a soft-deleted one, so the
        # membership events it publishes name that store, not the default one.
        store = collection.store || Spree::Store.with_deleted.find_by(id: collection.store_id)

        Spree::Current.with_store(store) do
          Spree::Collections::RegenerateProducts.call(collection: collection)
        end
      end
    end
  end
end
