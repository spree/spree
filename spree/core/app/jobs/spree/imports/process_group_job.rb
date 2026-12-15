module Spree
  module Imports
    class ProcessGroupJob < Spree::Imports::BaseJob
      # A large import fans out into many group jobs; without a cap they
      # occupy every worker thread as one frees up, starving checkout-critical
      # queues that share the pool. Cap concurrent groups per import at 75%
      # of JOB_THREADS (at least 1), or SPREE_IMPORT_JOB_CONCURRENCY when set
      # (0 disables the cap) — excess jobs wait as blocked executions, not in
      # worker threads. Both values are read by the process enqueueing the
      # import, so on a split web/worker deployment set the explicit override
      # on the web service. The semaphore duration must outlive the slowest
      # group; expiry just lifts the cap, it doesn't lose jobs. Solid
      # Queue-specific (no-op on other adapters).
      import_concurrency = ENV['SPREE_IMPORT_JOB_CONCURRENCY'].presence&.to_i ||
        [Integer(ENV.fetch('JOB_THREADS', 3)) * 3 / 4, 1].max
      if import_concurrency.positive? && respond_to?(:limits_concurrency)
        limits_concurrency to: import_concurrency, key: ->(import_id, _row_ids) { import_id }, duration: 30.minutes
      end

      # Rows are loaded in slices so a large group never holds every ImportRow
      # (and its raw CSV data) in memory for the whole job.
      ROWS_BATCH_SIZE = 100

      # Reported when a group has more rows than one group may hold.
      class GroupTooLarge < StandardError; end

      def perform(import_id, row_ids)
        import = Spree::Import.find(import_id)
        Spree::Current.store = import.store

        process_group(import, row_ids)
      end

      private

      def process_group(import, row_ids)
        with_store_content_locale(import.store) do
          mappings = import.mappings.mapped.to_a
          schema_fields = import.schema_fields
          large = import.large_import?
          grouped = import.group_column.present? && mappings.any? { |m| m.schema_field == import.group_column }
          started_at = Time.current
          processed_rows = []

          skipping_row_events(import) do
            next process_whole_group(import, row_ids, mappings, schema_fields, large) if import.processes_groups?

            row_ids.each_slice(ROWS_BATCH_SIZE) do |ids|
              # Skip rows already completed on a prior attempt so retries don't double-process them.
              rows = import.rows.where(id: ids).pending_and_failed.order(:row_number).to_a
              # Share the already-loaded import across rows: each row's processor reads
              # `row.import` (store, ability, lookup cache), and without this every row
              # lazily loads its own Import instance and rebuilds all of that per row.
              rows.each { |row| row.association(:import).target = import }

              if large
                Spree::Events.disable do
                  rows.each { |row| row.bulk_process!(mappings: mappings, schema_fields: schema_fields) }
                end
              elsif grouped
                # A group is one product plus its variants: per-record lifecycle
                # events (variant.created, price.created, product.updated per
                # touch) are noise to subscribers — one product event is published
                # for the whole group below. import_row.* events still flow.
                Spree::Events.disable_lifecycle do
                  rows.each { |row| row.process!(mappings: mappings, schema_fields: schema_fields) }
                end
              else
                rows.each do |row|
                  row.process!(mappings: mappings, schema_fields: schema_fields)
                end
              end
              processed_rows.concat(rows)
            end

            publish_group_events(processed_rows, started_at) if grouped
          end

          # Outside `skipping_row_events` on purpose: the import's own
          # lifecycle (`import.progress`, `import.completed`) is a handful of
          # events per run and stays observable even for seeded data.
          check_import_completion(import, large)
        end
      end

      # A type that writes a whole group at once, such as one order from its
      # lines, gets every row of the group in one call. A group above the limit
      # fails without being processed.
      def process_whole_group(import, row_ids, mappings, schema_fields, large)
        limit = Spree::Config.max_import_group_rows
        # Batches of ungrouped rows are never larger than ProcessJob's batch,
        # so anything bigger is one real group, refused before it is loaded.
        return fail_oversized_group(import, row_ids, limit) if row_ids.size > [limit, Spree::Imports::ProcessJob::GROUP_BATCH_SIZE].max

        rows = import.rows.where(id: row_ids).pending_and_failed.order(:row_number).to_a
        return if rows.empty?

        rows.each { |row| row.association(:import).target = import }
        # Rows without a group value, and files with no group column mapped,
        # arrive in batches of unrelated rows: each of those rows is a unit of
        # its own. The key is the one ProcessJob grouped the rows by.
        units = rows.group_by { |row| import.group_key(row.attribute_by_schema_field(import.group_column, mappings)) || row.id }
        process_units = lambda do
          units.each_value do |unit|
            next fail_oversized_group(import, unit.map(&:id), limit) if unit.size > limit

            Spree::ImportRow.process_group!(import, unit, mappings: mappings, schema_fields: schema_fields)
          end
        end
        # Like bulk processing, a large import publishes no per-row events.
        large ? Spree::Events.disable(&process_units) : process_units.call
      end

      # Every row fails with the same message. Reported once rather than as an
      # event per row: loading the rows is what the limit exists to avoid.
      def fail_oversized_group(import, row_ids, limit)
        message = I18n.t('spree.import_group_too_large', count: row_ids.size, limit: limit)
        Rails.error.report(GroupTooLarge.new(message), handled: true, source: 'spree.core',
                                                       context: { import_id: import.id, rows: row_ids.size })
        import.rows.where(id: row_ids).pending_and_failed.update_all(status: 'failed', validation_errors: message, updated_at: Time.current)
      end

      # Seeded catalogs (sample/demo data) shouldn't reach webhooks or
      # analytics. Scoped to the rows: the import's own lifecycle events stay
      # observable. Some types are always silent, whatever the preference says.
      def skipping_row_events(import, &block)
        return Spree::Events.disable(&block) if import.preferred_skip_events || import.silent_rows?

        block.call
      end

      # One event per product touched by this group: `product.created` when the
      # product came into existence during this run, `product.updated` otherwise
      # (including retries of a group whose first attempt created it).
      def publish_group_events(rows, started_at)
        products = rows.select { |row| row.status == 'completed' }.filter_map do |row|
          item = row.item
          next item if item.is_a?(Spree::Product)

          item.product if item.respond_to?(:product)
        end.uniq

        products.each do |product|
          event = product.created_at >= started_at ? 'product.created' : 'product.updated'
          product.publish_event(event)
        end
      end

      # Completion is row-state-derived so retry-induced over-increments of the counter
      # stay harmless. The counter pre-check just shortcuts the row scan for workers
      # that obviously can't be the last group to finish. `in_flight` excludes orphaned
      # `processing` rows past the stall window so a dead worker can't block completion.
      def check_import_completion(import, large)
        Spree::Import.where(id: import.id).update_all(
          'completed_groups_count = COALESCE(completed_groups_count, 0) + 1'
        )
        import.reload

        if import.completed_groups_count >= import.processing_groups_count && import.rows.in_flight.none?
          Spree.import_complete_workflow.call(import: import) if import.status == 'processing'
        elsif large && (import.completed_groups_count % 10).zero?
          import.publish_event('import.progress')
        end
      end
    end
  end
end
