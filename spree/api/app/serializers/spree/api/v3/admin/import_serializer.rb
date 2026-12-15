module Spree
  module Api
    module V3
      module Admin
        # Admin API serializer for {Spree::Import} — drives the SPA import
        # wizard: mapping payload while `mapping`, poll counters afterwards.
        class ImportSerializer < V3::ImportSerializer
          typelize seller_name: [:string, nullable: true],
                   completed_rows_count: :number,
                   failed_rows_count: :number,
                   processing_errors: [:string, nullable: true],
                   delimiter: :string,
                   csv_headers: [:string, multi: true],
                   sample_row: 'Record<string, string | null>',
                   original_filename: [:string, nullable: true],
                   original_byte_size: [:number, nullable: true],
                   original_file_url: [:string, nullable: true],
                   price_list_id: [:string, nullable: true],
                   preset: [:string, nullable: true, comment: 'The platform export the file came from, e.g. shopify'],
                   options: 'Record<string, string>',
                   skip_events: :boolean,
                   update_existing: :boolean,
                   previous_import_id: [:string, nullable: true],
                   skipped_rows_count: :number,
                   scan_values: 'Record<string, string[]>',
                   preflight_sample: 'Record<string, string> | null'

          attributes :processing_errors, :delimiter, :preset

          attribute :options do |import|
            import.preferred_options.to_h
          end

          attribute :skip_events do |import|
            import.preferred_skip_events == true
          end

          attribute :update_existing, &:preferred_update_existing

          # The import whose mapping and options this one started from.
          attribute :previous_import_id do |import|
            import.previous_import&.prefixed_id
          end

          attribute :skipped_rows_count do |import|
            import.rows_status_counts['skipped'] || 0
          end

          typelize({ name: :string, type: [:string, comment: 'string, boolean, currency or select'],
                     required: :boolean,
                     label: :string,
                     help: [:string, nullable: true],
                     default: [:string, nullable: true],
                     value: [:string, nullable: true] },
                   multi: true, comment: 'Options this import takes, from its type and its preset')
          attribute :available_options do |import|
            import.option_descriptions.map { |option| option.except(:choices) }
          end

          typelize({ value: :string, label: :string, option: :string },
                   multi: true, comment: 'Choices of the select options in available_options')
          attribute :option_choices do |import|
            import.option_descriptions.flat_map { |option| Array(option[:choices]).map { |choice| choice.merge(option: option[:name]) } }
          end

          # The file scan: the whole file read once before the import starts.
          typelize({ status: [:string, comment: 'running, completed or failed'],
                     error: [:string, nullable: true],
                     rows_count: [:number, nullable: true],
                     groups_count: [:number, nullable: true],
                     key_field: [:string, nullable: true, comment: 'The field records are matched on, e.g. slug'],
                     records_count: [:number, nullable: true],
                     new_count: [:number, nullable: true],
                     existing_count: [:number, nullable: true] },
                   nullable: true)
          attribute :scan do |import|
            scan = import.scan.to_h
            next nil if scan.blank?

            preflight = scan['preflight'].to_h
            {
              status: scan['status'], error: scan['error'], rows_count: scan['rows_count'], groups_count: scan['groups_count'],
              key_field: preflight['key_field'], records_count: preflight['records_count'],
              new_count: preflight['new_count'], existing_count: preflight['existing_count']
            }
          end

          # Distinct values of the type's scan fields, e.g. payment_gateway.
          attribute :scan_values do |import|
            import.scan.to_h['values'] || {}
          end

          typelize({ code: [:string, comment: 'e.g. duplicate_sku, missing_key, required_blank, unknown_stock_location'],
                     message: :string,
                     field: [:string, nullable: true],
                     value: [:string, nullable: true],
                     count: :number,
                     rows: [:number, multi: true] },
                   multi: true, comment: 'Problems the file scan found, with the first row numbers of each')
          attribute :preflight_problems do |import|
            Array(import.scan.to_h.dig('preflight', 'problems'))
          end

          # One record as Spree will write it, by schema field.
          attribute :preflight_sample do |import|
            import.scan.to_h.dig('preflight', 'sample')
          end

          # The list a price-list import writes into; nil for every other type.
          attribute :price_list_id do |import|
            import.try(:price_list_prefixed_id)
          end

          # Who ran it, for the operator's list — `seller_id` is on the base,
          # and the name rides along so the column needs no second request.
          attribute :seller_name do |import|
            import.seller&.name
          end

          # The originally uploaded file — the audit trail. `original_file_url`
          # is our own streaming endpoint (JWT-authenticated), not a signed
          # ActiveStorage URL; see ExportSerializer#download_url.
          attribute :original_filename do |import|
            import.attachment.blob&.filename&.to_s if import.attachment.attached?
          end

          attribute :original_byte_size do |import|
            import.attachment.blob&.byte_size if import.attachment.attached?
          end

          attribute :original_file_url do |import|
            next nil unless import.attachment.attached?

            Spree::Core::Engine.routes.url_helpers.download_api_v3_admin_import_path(
              id: import.prefixed_id
            )
          end

          attribute :completed_rows_count do |import|
            import.rows_status_counts['completed'] || 0
          end

          attribute :failed_rows_count do |import|
            import.rows_status_counts['failed'] || 0
          end

          typelize({ name: [:string, comment: 'Canonical field name used in mappings, e.g. slug'],
                     label: [:string, comment: 'Human-readable label'],
                     required: [:boolean, comment: 'Whether the field must be mapped before processing'] },
                   multi: true, comment: 'Canonical columns of this import type, including per-store custom field columns')
          attribute :schema_fields do |import|
            import.schema_fields.map do |field|
              { name: field[:name], label: field[:label], required: field[:required].present? }
            end
          end

          # Mapping-state only: these read the attached blob, which the 2s
          # processing poll must never do.
          attribute :csv_headers do |import|
            import.mapping? ? (import.csv_headers || []) : []
          end

          attribute :sample_row do |import|
            import.mapping? ? import.sample_row : {}
          end

          many :mappings,
               resource: proc { Spree.api.admin_import_mapping_serializer }
        end
      end
    end
  end
end
