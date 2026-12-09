module Spree
  module Tags
    class BulkRemove
      prepend Spree::ServiceModule::Base

      def call(tag_names: [], records: [], context: 'tags')
        names = tag_names.map(&:strip).reject(&:blank?)
        return if names.empty? || records.empty?

        # Matches tag names whatever their letter case, the same as BulkAdd.
        tag_ids = ActsAsTaggableOn::Tag.named_any(names).pluck(:id)

        return if tag_ids.empty?

        record_class = records.first.class

        ActsAsTaggableOn::Tagging.where(
          taggable_id: records.pluck(:id),
          taggable_type: record_class.polymorphic_name,
          context: context,
          tag_id: tag_ids
        ).delete_all

        record_class.where(id: records.pluck(:id)).touch_all
      end
    end
  end
end
