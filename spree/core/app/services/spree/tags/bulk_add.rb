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

        # In id order, so a name held in several letter cases always resolves
        # to the same (oldest) tag.
        existing_tags = ActsAsTaggableOn::Tag.named_any(names).order(:id).to_a
        tags = names.filter_map { |name| find_or_create_tag(name, existing_tags) }.uniq(&:id)
        return if tags.empty?

        record_class = records.first.class
        record_ids = records.pluck(:id).uniq.sort

        record_class.transaction do
          # Locks the records so a concurrent bulk add for the same records
          # waits and then sees these taggings instead of inserting them again.
          record_class.where(id: record_ids).order(:id).lock.pluck(:id)
          # Locks the tags so a concurrent bulk change to other records waits
          # to recount them until these taggings are committed.
          ActsAsTaggableOn::Tag.where(id: tags.map(&:id)).order(:id).lock.pluck(:id)

          taggings_to_insert = taggings_attributes(tags, records, context: context, record_class: record_class)
          next if taggings_to_insert.empty?

          ActsAsTaggableOn::Tagging.insert_all(taggings_to_insert)
          Spree::Tags::BulkRemove.recount_taggings(tags.map(&:id))
          record_class.where(id: taggings_to_insert.pluck(:taggable_id).uniq).touch_all
        end
      end

      private

      def comparable_name(name)
        ActsAsTaggableOn.strict_case_match ? name : name.downcase
      end

      # Prefers the tag spelled exactly as given, then one in another letter
      # case. A tag another request created meanwhile fails the uniqueness
      # validation, so it is looked up again; a name that is invalid (eg. too
      # long) gives no tag.
      def find_or_create_tag(name, existing_tags)
        tag = existing_tags.find { |existing| existing.name == name } ||
              existing_tags.find { |existing| comparable_name(existing.name) == comparable_name(name) } ||
              ActsAsTaggableOn::Tag.create_or_find_by(name: name)
        return tag if tag.persisted?

        ActsAsTaggableOn::Tag.named(name).order(:id).first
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
