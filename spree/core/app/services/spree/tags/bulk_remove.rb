module Spree
  module Tags
    class BulkRemove
      prepend Spree::ServiceModule::Base

      # `insert_all` and `delete_all` skip the tagging's counter cache, so the
      # bulk tag services count each tag's taggings again afterwards.
      #
      # @param tag_ids [Array<Integer>]
      def self.recount_taggings(tag_ids)
        return unless ActsAsTaggableOn.tags_counter

        tags_table = ActsAsTaggableOn::Tag.quoted_table_name
        taggings_table = ActsAsTaggableOn::Tagging.quoted_table_name

        ActsAsTaggableOn::Tag.where(id: tag_ids).update_all(
          "taggings_count = (SELECT COUNT(*) FROM #{taggings_table} WHERE #{taggings_table}.tag_id = #{tags_table}.id)"
        )
      end

      def call(tag_names: [], records: [], context: 'tags')
        names = tag_names.map(&:strip).compact_blank
        return if names.empty? || records.empty?

        # Matches tag names whatever their letter case, the same as BulkAdd.
        tag_ids = ActsAsTaggableOn::Tag.named_any(names).pluck(:id)

        return if tag_ids.empty?

        record_class = records.first.class
        record_ids = records.pluck(:id).uniq.sort

        record_class.transaction do
          # Records then tags, each in id order, the same as BulkAdd, so the two
          # never wait on each other in a cycle and recount committed taggings.
          record_class.where(id: record_ids).order(:id).lock.pluck(:id)
          ActsAsTaggableOn::Tag.where(id: tag_ids).order(:id).lock.pluck(:id)

          taggings = ActsAsTaggableOn::Tagging.where(
            taggable_id: record_ids,
            taggable_type: record_class.polymorphic_name,
            context: context,
            tag_id: tag_ids
          )
          untagged_ids = taggings.distinct.pluck(:taggable_id)
          next if untagged_ids.empty?

          taggings.delete_all
          self.class.recount_taggings(tag_ids)
          record_class.where(id: untagged_ids).touch_all
        end
      end
    end
  end
end
