module Spree
  class ImportRow < Spree.base_class
    publishes_events :completed, :failed

    has_prefix_id :imrow

    # Set event prefix for ImportRow
    self.event_prefix = 'import_row'

    #
    # Associations
    #
    belongs_to :import, class_name: 'Spree::Import', counter_cache: :rows_count
    belongs_to :item, polymorphic: true, optional: true # eg. Spree::Variant, Spree::Order, etc.
    delegate :store, to: :import

    #
    # Validations
    #
    validates :data, presence: true
    validates :row_number, uniqueness: { scope: :import_id }, numericality: { only_integer: true, greater_than: 0 }, presence: true

    #
    # Ransack configuration
    #
    self.whitelisted_ransackable_attributes = %w[status row_number]

    #
    # Status
    #
    # No state machine — a row's whole lifecycle already lives in +process!+,
    # which is the only thing that moves it. The events publish from the write
    # rather than a transition callback.
    include Spree::HasStatus
    has_status :pending, :processing, :completed, :failed, default: :pending

    # How long a row may sit in `processing` before we consider its owning worker dead
    # (OOM, SIGKILL, deploy without graceful drain — none of these trigger a Sidekiq
    # retry). After this window, stalled rows no longer block the import from completing.
    STALLED_PROCESSING_AFTER = 1.hour

    #
    # Scopes
    #
    scope :pending_and_failed, -> { where(status: %i[pending failed]) }
    scope :processed, -> { where(status: %i[completed failed]) }
    # Rows still legitimately blocking import completion: `pending` (not started) or
    # `processing` with a recent updated_at (worker still alive). Orphaned `processing`
    # rows past the stall window are excluded so a dead worker can't permanently block
    # completion — operators can clean those up separately.
    scope :in_flight, -> {
      where(status: :pending).or(where(status: :processing).where(updated_at: STALLED_PROCESSING_AFTER.ago..))
    }

    def data_json
      @data_json ||= JSON.parse(data)
    rescue JSON::ParserError
      {}
    end

    def to_schema_hash
      @to_schema_hash ||= begin
        mappings = import.mappings.mapped
        schema_fields = import.schema_fields

        attributes = {}
        schema_fields.each do |field|
          attributes[field[:name]] = attribute_by_schema_field(field[:name], mappings)
        end
        attributes
      end
    end

    def attribute_by_schema_field(schema_field, mappings = nil)
      mappings ||= import.mappings.mapped

      mapping = mappings.find { |m| m.schema_field == schema_field }
      return unless mapping&.mapped?

      data_json[mapping.file_column]
    end

    # @deprecated Write the status — removed in 6.3. A row's lifecycle belongs
    #   to +process!+, which is the only thing that should move it.
    def start_processing!
      Spree::Deprecation.warn('Spree::ImportRow#start_processing! is deprecated and will be removed in Spree 6.3. Use #process! instead.')
      update!(status: 'processing')
    end

    # @deprecated Write the status — removed in 6.3.
    def complete!
      Spree::Deprecation.warn('Spree::ImportRow#complete! is deprecated and will be removed in Spree 6.3. Use #process! instead.')
      update!(status: 'completed')
      publish_event('import_row.completed')
      true
    end

    # @deprecated Write the status — removed in 6.3.
    def fail!
      Spree::Deprecation.warn('Spree::ImportRow#fail! is deprecated and will be removed in Spree 6.3. Use #process! instead.')
      update!(status: 'failed')
      publish_event('import_row.failed')
      true
    end

    def process!(mappings: nil, schema_fields: nil)
      update!(status: 'processing')
      self.item = import.row_processor_class.new(self, mappings: mappings, schema_fields: schema_fields).process!
      self.validation_errors = nil # clear a stale error when a retried row succeeds
      update!(status: 'completed')
      publish_event('import_row.completed')
    rescue StandardError => e
      Rails.error.report(e, handled: true, context: { import_row_id: id }, source: 'spree.core')
      self.validation_errors = e.message
      update!(status: 'failed')
      publish_event('import_row.failed')
    end

    # Processes the rows of one group as a single unit, for import types that
    # write a whole group at once (see Spree::Import#processes_groups?). The
    # rows share one transaction and one outcome: every row is completed with
    # the same item, or failed with the same error.
    #
    # @param import [Spree::Import]
    # @param rows [Array<Spree::ImportRow>] the group's rows, in file order
    def self.process_group!(import, rows, mappings:, schema_fields:)
      scope = where(id: rows.map(&:id))
      scope.update_all(status: 'processing', updated_at: Time.current)

      begin
        # A savepoint, so a failed group rolls back even when the caller
        # already holds a transaction. The rows' outcome is written in it too,
        # so the record and the rows that point at it commit together. A
        # rolled-back savepoint answers nil, whatever the block had built.
        outcome = ApplicationRecord.transaction(requires_new: true) do
          item = import.process_group!(rows, mappings: mappings, schema_fields: schema_fields)
          if item
            write_group_outcome(scope, { status: 'completed', item_type: item.class.polymorphic_name, item_id: item.id,
                                         validation_errors: nil })
          end
        end
      rescue StandardError => e
        Rails.error.report(e, handled: true, context: { import_row_ids: rows.map(&:id) }, source: 'spree.core')
        outcome = write_group_outcome(scope, { status: 'failed', validation_errors: e.message })
      end

      # Nothing was written: the type returned nothing, or the group was
      # rolled back with ActiveRecord::Rollback, even as it committed.
      outcome ||= write_group_outcome(scope, { status: 'failed', validation_errors: I18n.t('spree.import_group_not_written') })

      # Published once the outcome has committed, including a transaction the
      # caller holds, and never when that one rolls back. Whether events are
      # on is read now: the commit may come after `Spree::Events.disable` ends.
      return unless Spree::Events.enabled?

      ActiveRecord.after_all_transactions_commit { publish_group_outcome(rows, outcome) }
    end

    def self.write_group_outcome(scope, outcome)
      outcome[:updated_at] = Time.current
      scope.update_all(outcome)
      outcome
    end
    private_class_method :write_group_outcome

    def self.publish_group_outcome(rows, outcome)
      rows.each do |row|
        row.assign_attributes(outcome)
        row.clear_changes_information
        row.publish_event("import_row.#{outcome[:status]}")
      end
    end
    private_class_method :publish_group_outcome

    # Bulk processing mode for large imports.
    # Uses update_columns to skip callbacks, validations, and event publishing.
    def bulk_process!(mappings:, schema_fields:)
      update_columns(status: 'processing', updated_at: Time.current)
      processor = import.row_processor_class.new(self, mappings: mappings, schema_fields: schema_fields)
      self.item = processor.process!
      update_columns(status: 'completed', item_type: item.class.name, item_id: item.id, validation_errors: nil, updated_at: Time.current)
    rescue StandardError => e
      Rails.error.report(e, handled: true, context: { import_row_id: id }, source: 'spree.core')
      update_columns(status: 'failed', validation_errors: e.message, updated_at: Time.current)
    end

  end
end
