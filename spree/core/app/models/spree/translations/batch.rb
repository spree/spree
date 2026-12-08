module Spree
  module Translations
    # Atomically upserts translations across MANY records of (possibly)
    # different translatable resource types in one operation — the domain
    # behind +POST /api/v3/admin/translations/batch+.
    #
    # The input is a flat list of independent registry writes, each naming its
    # own +resource_type+ + +resource_id+ (no nested parent-owns-children
    # payload), so there's no per-model branching. Records are resolved within
    # the current store, then upserted in a single transaction: any failure
    # rolls back the whole batch and surfaces the offending entry's index via a
    # typed {EntryError}.
    #
    # @example
    #   Spree::Translations::Batch.new(entries).process! do |record|
    #     authorize!(:update, record)
    #   end
    class Batch
      include ActiveModel::Model

      # Raised when the batch payload is empty (or not a list of entries).
      class EmptyError < StandardError; end

      # Raised when an entry can't be processed — unknown/non-translatable
      # resource type, a record missing in the current store, or an invalid
      # save. Carries the entry +index+ so the caller can map the error back to
      # the offending row.
      class EntryError < StandardError
        attr_reader :index

        def initialize(message, index)
          @index = index
          super(message)
        end
      end

      # @return [Array<Spree.base_class>] records written by the last successful {#process!}
      attr_reader :records

      # @param entries [Array<Hash>] [{ resource_type:, resource_id:, values: { locale => { field => value } } }]
      # @param store [Spree::Store] the store every record must belong to
      def initialize(entries, store: Spree::Store.current)
        @entries = Array(entries)
        @store = store
        @records = []
      end

      # Distinct write permissions a caller needs to authorize this batch —
      # one per resource type present.
      #
      # Each resource names its own, because several are guarded by a
      # permission not named after them: an option type rides
      # `write_products`, a policy rides `write_settings`. Deriving the name
      # from the type produced strings outside the permission catalog, which
      # no credential could hold and which the API therefore skipped — so a
      # grant narrowed to reading could still rewrite a store's policy text.
      #
      # Asked of the record where there is one, because a custom field's value
      # is guarded by the permission of the record it is on.
      #
      # A type that resolves to nothing is left out; `resolve_record!` is what
      # reports it, one entry at a time with its index.
      #
      # @return [Array<String>]
      def required_scopes
        @entries.filter_map do |entry|
          (find_record(entry) || resource_class(entry[:resource_type]))&.translation_write_permission
        end.uniq
      end

      # Upserts every entry in one transaction. Yields each resolved record
      # before it is written so the caller can authorize it; a raised error in
      # the block (or any entry failure) rolls back the whole batch.
      #
      # @yieldparam record [Spree.base_class] the resolved record, pre-write
      # @raise [EmptyError] when there are no entries
      # @raise [EntryError] when an entry can't be resolved or saved
      # @return [Array<Spree.base_class>] the written records
      def process!
        raise EmptyError if @entries.empty?

        @records = []
        ActiveRecord::Base.transaction do
          @entries.each_with_index do |entry, index|
            record = resolve_record!(entry, index)
            yield record if block_given?
            upsert!(record, entry[:values], index)
            @records << record
          end
        end
        @records
      end

      private

      def upsert!(record, values, index)
        record.upsert_translations(values)
      rescue ActiveRecord::RecordInvalid => e
        raise EntryError.new(e.record.errors.full_messages.join(', '), index)
      rescue ActiveRecord::RecordNotFound
        # Deleted between the lookup and the write.
        raise EntryError.new("Resource not found: #{record.prefixed_id}", index)
      end

      def resolve_record!(entry, index)
        raise EntryError.new("Unknown translatable resource type: #{entry[:resource_type]}", index) if resource_class(entry[:resource_type]).nil?

        find_record(entry) || raise(EntryError.new("Resource not found: #{entry[:resource_id]}", index))
      end

      # Read once per entry, found or not: the permission check and the write
      # ask for the same record, so one the check did not see is never written.
      def find_record(entry)
        @found_records ||= {}
        @found_records.fetch(entry.values_at(:resource_type, :resource_id)) do |key|
          klass = resource_class(entry[:resource_type])
          relation = klass.respond_to?(:translatable_scope) ? klass.translatable_scope(@store) : klass.for_store(@store) if klass
          record = relation&.find_by_prefix_id(entry[:resource_id])
          # A record left behind by its owner cannot be authorized, so it reads as not found.
          @found_records[key] = (record if record&.translation_owner)
        end
      end

      # Memoized per instance so a batch of N entries doesn't rebuild the
      # registry map N times. A Batch is request-scoped, so dev-mode class
      # reloads are still picked up on the next request.
      def resource_class(token)
        @resource_class_map ||= Hash.new { |h, t| h[t] = Spree::Translations.resource_class(t) }
        @resource_class_map[token]
      end
    end
  end
end
