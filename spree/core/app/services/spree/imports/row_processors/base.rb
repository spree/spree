module Spree
  module Imports
    module RowProcessors
      class Base
        def initialize(row, mappings: nil, schema_fields: nil)
          @row = row
          @import = row.import
          # The preset's transform runs here, so every processor gets it
          # without knowing presets exist.
          @attributes = if mappings && schema_fields
                          import.transform_row(build_schema_hash(row, mappings, schema_fields), row.data_json)
                        else
                          row.to_schema_hash
                        end
        end

        attr_reader :row, :import, :attributes

        # Whether this processor writes the row's `custom_field.*` columns
        # (see #assign_custom_fields). An import offers those columns in its
        # template only when it does.
        class_attribute :writes_custom_fields, default: false
        # Columns a seller's import ignores. Its template leaves them out too.
        class_attribute :seller_withheld_fields, default: []

        def process!
          raise NotImplementedError, 'Subclasses must implement the process! method'
        end

        private

        # Skips the row when "Update existing records" is off and the record
        # already exists, unless an earlier row of this same import wrote it
        # (a product's variant rows, or a retry). Creation time proves
        # nothing: another import may have created it after this one was
        # uploaded.
        #
        # @param record [ActiveRecord::Base]
        # @raise [Spree::Imports::RowSkipped]
        def skip_existing!(record)
          return if import.preferred_update_existing
          return if record.new_record? || written_by_this_import?(record)

          raise Spree::Imports::RowSkipped, I18n.t('spree.import_row_skipped_existing')
        end

        # Whether a row of this import wrote the record. A failed row links
        # only a record it created (see #claim!), so a retry can finish it. A
        # processor whose rows link a child record (a variant of the product)
        # widens it.
        #
        # @param record [ActiveRecord::Base]
        # @return [Boolean]
        def written_by_this_import?(record)
          import.rows.exists?(item: record)
        end

        # Links a record this row just created to the row before the rest of
        # the row is written, so the record stays this import's even if the
        # row then fails. The caller knows it created the record: a workflow
        # that saves it twice clears `previously_new_record?`.
        #
        # @param record [ActiveRecord::Base]
        def claim!(record)
          row.item = record
          row.update_columns(item_type: record.class.name, item_id: record.id) if row.persisted?
        end

        # Memoizes a shared-record lookup (including nil misses) in the import's
        # per-job cache so repeated rows don't re-run the same query.
        def cached_lookup(*key)
          cache = import.row_lookup_cache
          return cache[key] if cache.key?(key)

          cache[key] = yield
        end

        # Writes the row's `custom_field.<namespace>.<key>` columns onto the
        # record. A column naming no definition of the import's store is
        # ignored. `clear_blank` says whether an empty cell removes the value
        # the record has, or leaves it alone.
        def assign_custom_fields(record, clear_blank: true)
          return unless record.class.included_modules.include?(Spree::HasCustomFields)

          values = custom_field_cells(record)
          return if values.empty?

          # A record this row created has no values yet.
          stored = record.previously_new_record? ? {} : stored_custom_field_ids(record, values.keys)
          nested_attrs = values.filter_map do |definition, value|
            next if value.blank? && (!clear_blank || !stored.key?(definition.id))

            { id: stored[definition.id], custom_field_definition_id: definition.id, value: value.to_s.strip,
              type: definition.field_type_class_name }.compact
          end

          record.update!(custom_fields_attributes: nested_attrs) unless nested_attrs.empty?
        end

        # The row's cells, by the definition each column names.
        def custom_field_cells(record)
          attributes.each_with_object({}) do |(column, value), cells|
            next unless column.to_s.start_with?('custom_field.')

            namespace, key = record.extract_namespace_and_key(column.to_s.delete_prefix('custom_field.'))
            definition = cached_lookup(:custom_field_definition, namespace, key, record.class.name) do
              row.store.custom_field_definitions.find_by(namespace: namespace, key: key, resource_type: record.class.name)
            end
            cells[definition] = value if definition
          end
        end

        # Definition id => id of the value the record holds.
        def stored_custom_field_ids(record, definitions)
          record.custom_fields.unscope(:includes).where(custom_field_definition_id: definitions.map(&:id)).
            pluck(:custom_field_definition_id, :id).to_h
        end

        def build_schema_hash(row, mappings, schema_fields)
          attributes = {}
          schema_fields.each do |field|
            mapping = mappings.find { |m| m.schema_field == field[:name] }
            next unless mapping&.mapped?

            attributes[field[:name]] = row.data_json[mapping.file_column]
          end
          attributes
        end
      end
    end
  end
end
