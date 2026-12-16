module Spree
  module Imports
    # Changes an import while it is being mapped: its preset, options,
    # switches and column mapping. Switching the preset guesses the mapping
    # again, and any change the file scan depends on runs the scan again.
    class UpdateMapping < Spree::Workflow
      include Spree::Imports::MappingColumns

      hooks :validate, :after_update_mapping

      # @param import [Spree::Import]
      # @param attributes [Hash] any of `preset`, `options`, `skip_events`,
      #   `update_existing` and `mappings` (`[{ schema_field:, file_column: }]`)
      # @return [Spree::ServiceModule::Result] value is the import
      def perform(import:, attributes:)
        super
        @attributes = attributes.to_h.with_indifferent_access

        step :ensure_mapping
        run_hooks :validate

        ApplicationRecord.transaction do
          step :assign_preset
          step :assign_settings
          step :save_import
          step :remap
          step :apply_mappings
          run_hooks :after_update_mapping
        end

        step :rescan
        success(import)
      end

      private

      def ensure_mapping
        failure(import, :import_not_mapping) unless import.status == 'mapping'
      end

      def assign_preset
        return unless attributes.key?(:preset)

        preset = attributes[:preset].presence
        @preset_changed = preset.to_s != import.preferred_preset.to_s
        return unless @preset_changed

        import.preferred_preset = preset
        # Options of the previous preset no longer apply; the new one's
        # defaults are filled in when the mapping is guessed again.
        names = import.available_options.pluck(:name)
        import.preferred_options = import.preferred_options.to_h.slice(*names)
        import.preferred_skip_events = preset.present? && import.seller_id.nil? unless attributes.key?(:skip_events)
      end

      def assign_settings
        if attributes.key?(:options)
          import.preferred_options = import.preferred_options.to_h.merge(attributes[:options].to_h.transform_values { |value| value&.to_s })
          @options_changed = true
        end
        # A seller's import always publishes events: the marketplace's
        # webhooks and syncs are not the seller's to silence.
        import.preferred_skip_events = attributes[:skip_events] if attributes.key?(:skip_events) && import.seller_id.nil?
        import.preferred_update_existing = attributes[:update_existing] if attributes.key?(:update_existing)
      end

      def save_import
        failure(import) unless import.save
      end

      def remap
        return unless @preset_changed

        result = Spree.import_start_mapping_workflow.call(import: import, remap: true)
        failure(import, result.error.value) if result.failure?
      end

      def apply_mappings
        rows = import.mappings.index_by(&:schema_field)
        headers = import.csv_headers
        # The preset in effect, so a mapping-only update is held to it too.
        unavailable = Array(import.preset_class&.unavailable_fields(import))
        Array(attributes[:mappings]).each do |entry|
          entry = entry.to_h.with_indifferent_access
          column = entry[:file_column].presence
          if column && headers.any? && headers.exclude?(column)
            import.errors.add(:base, :unknown_file_column, column: column)
            next
          end
          if column && unavailable.include?(entry[:schema_field].to_s)
            import.errors.add(:base, :unavailable_field, field: field_label(entry[:schema_field]))
            next
          end

          rows[entry[:schema_field].to_s]&.file_column = column
        end
        failure(import, import.errors) if import.errors.any?

        # Read after every entry, so a field named twice is saved as it ends up.
        changed = rows.values.select(&:file_column_changed?)
        save_mapping_columns(changed)
        import.mappings.reload
        @mappings_changed = changed.any?
      end

      def field_label(name)
        import.schema_fields.find { |field| field[:name] == name.to_s }&.dig(:label) || name.to_s
      end

      # Switching the preset already started a scan through the mapping.
      def rescan
        return if @preset_changed
        return unless @options_changed || @mappings_changed

        Spree::Imports::ScanJob.start(import)
      end
    end
  end
end
