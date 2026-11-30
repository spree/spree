module Spree
  module Collections
    # Updates a collection. The single gate for collection edits, as
    # Spree::Collections::Create is for creation: a :validate handler reads
    # `collection.changes` to see the edit before it is written.
    # Its `rules` and `publications` sets, when the attributes carry them, save with it.
    class Update < Spree::Workflow
      hooks :validate, :after_update

      # @param collection [Spree::Collection]
      # @param attributes [Hash]
      # @return [Spree::ServiceModule::Result] value is the collection
      def perform(collection:, attributes: {})
        super

        step :assign_attributes
        run_hooks :validate

        ApplicationRecord.transaction do
          step :save_collection
          run_hooks :after_update
        end

        success(collection)
      end

      private

      def assign_attributes
        collection.assign_attributes(attributes.to_h)
      end

      def save_collection
        failure(collection) unless collection.save
      end
    end
  end
end
