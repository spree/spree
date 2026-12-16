module Spree
  module Categories
    # Updates a category. The single gate for category edits, as
    # Spree::Categories::Create is for creation: a :validate handler reads
    # `category.changes` to see the edit before it is written.
    # Its `publications` set, when the attributes carry one, saves with it.
    class Update < Spree::Workflow
      hooks :validate, :after_update

      # @param category [Spree::Category]
      # @param attributes [Hash]
      # @return [Spree::ServiceModule::Result] value is the category
      def perform(category:, attributes: {})
        super

        step :assign_attributes
        run_hooks :validate

        ApplicationRecord.transaction do
          step :save_category
          run_hooks :after_update
        end

        success(category)
      end

      private

      def assign_attributes
        category.assign_attributes(attributes.to_h)
      end

      def save_category
        failure(category) unless category.save
      end
    end
  end
end
