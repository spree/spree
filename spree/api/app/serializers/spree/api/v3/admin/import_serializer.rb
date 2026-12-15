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
                   revertable: :boolean,
                   revert_kept: '{ item_type: string; item_id: string; reason: string }[]',
                   payment_gateways: 'Record<string, string>',
                   payment_gateway_values: [:string, multi: true],
                   unmapped_payment_gateways: [:string, multi: true],
                   channel_id: [:string, nullable: true],
                   market_id: [:string, nullable: true],
                   suggested_order_number_start: [:number, nullable: true]

          attributes :processing_errors, :delimiter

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

          # Whether "Revert import" applies now: a completed import of orders,
          # gift cards or saved cards.
          attribute :revertable, &:can_be_reverted?

          # What reverting kept, and why: records changed since the import.
          attribute :revert_kept do |import|
            import.preferred_revert_kept.map { |entry| entry.to_h.slice('item_type', 'item_id', 'reason') }
          end

          # Orders imports only. Each payment provider the file names, mapped to
          # a payment method id or `record_only`.
          attribute :payment_gateways do |import|
            import.try(:payment_gateways).to_h
          end

          # Mapping-state only, like `csv_headers`: the providers found in the file.
          attribute :payment_gateway_values do |import|
            import.mapping? ? import.try(:payment_gateway_values).to_a : []
          end

          attribute :unmapped_payment_gateways do |import|
            import.mapping? ? import.try(:unmapped_payment_gateways).to_a : []
          end

          attribute :channel_id do |import|
            import.try(:channel_id).presence
          end

          attribute :market_id do |import|
            import.try(:market_id).presence
          end

          # Where Spree's own order numbers could start, above the imported ones.
          attribute :suggested_order_number_start do |import|
            import.try(:suggested_order_number_start)
          end

          many :mappings,
               resource: proc { Spree.api.admin_import_mapping_serializer }
        end
      end
    end
  end
end
