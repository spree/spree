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
                   skip_events: :boolean

          attributes :processing_errors, :delimiter

          include Spree::Api::V3::ImportPresetDetails

          # Sellers cannot set it, so it is the operator's alone.
          attribute :skip_events do |import|
            import.preferred_skip_events == true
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
