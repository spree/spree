module Spree
  module Tags
    class BulkAdd
      prepend Spree::ServiceModule::Base

      # Adds the given tags to the given records. Existing tags are reused
      # whatever their letter case, the same as saving a record's tag list,
      # and a record that already carries a tag is left as it is.
      #
      # @param tag_names [Array<String>] eg. ['tag1', 'tag2']
      # @param records [Array<Spree::Taggable>] eg. Spree::Product, Spree::User
      # @param context [String] default: 'tags'
      # @return [Spree::ServiceModule::Base::Result]
      def call(tag_names: [], records: [], context: 'tags')
        names = tag_names.map(&:strip).compact_blank.uniq { |name| comparable_name(name) }
        return if names.empty? || records.empty?

        # A name the tag fails to validate with (eg. too long) comes back unsaved.
        tags = ActsAsTaggableOn::Tag.find_or_create_all_with_like_by_name(names).select(&:persisted?)
        return if tags.empty?

        record_class = records.first.class
        record_ids = records.pluck(:id).uniq.sort

        record_class.transaction do
          # Locks the records so a concurrent bulk add for the same records
          # waits and then sees these taggings instead of inserting them again.
          record_class.where(id: record_ids).order(:id).lock.pluck(:id)

          taggings_to_insert = taggings_attributes(tags, records, context: context, record_class: record_class)
          next if taggings_to_insert.empty?

          ActsAsTaggableOn::Tagging.insert_all(taggings_to_insert)
          record_class.where(id: taggings_to_insert.pluck(:taggable_id).uniq).touch_all
        end
      end

      private

      def comparable_name(name)
        ActsAsTaggableOn.strict_case_match ? name : name.downcase
      end

      # Mirrors the gem's own tagging save, which stores the taggable's tenant
      # (its `store_id` for store-owned records) as a string on each tagging.
      # Pairs that are already tagged are skipped: the unique index treats the
      # empty `tagger_id` as distinct, so it would not reject a repeat.
      def taggings_attributes(tags, records, context:, record_class:)
        existing_pairs = ActsAsTaggableOn::Tagging.where(
          taggable_id: records.pluck(:id),
          taggable_type: record_class.polymorphic_name,
          context: context,
          tag_id: tags.map(&:id),
          tagger_id: nil
        ).pluck(:taggable_id, :tag_id).to_set

        records.uniq(&:id).flat_map do |record|
          tags.filter_map do |tag|
            next if existing_pairs.include?([record.id, tag.id])

            {
              taggable_id: record.id,
              taggable_type: record_class.polymorphic_name,
              context: context,
              tag_id: tag.id,
              tenant: record.taggable_tenant&.to_s
            }
          end
        end
      end
    end
  end
end
