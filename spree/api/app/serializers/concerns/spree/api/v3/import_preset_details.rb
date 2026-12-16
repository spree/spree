module Spree
  module Api
    module V3
      # What the import wizard reads before an import starts: the preset and
      # options, the file scan and its preflight summary, and the skipped row
      # count afterwards. Shared by the operator's and a seller's serializer,
      # so both panels show the same review step.
      module ImportPresetDetails
        extend ActiveSupport::Concern

        included do
          typelize preset: [:string, nullable: true, comment: 'The platform export the file came from, e.g. shopify'],
                   options: 'Record<string, string>',
                   update_existing: :boolean,
                   previous_import_id: [:string, nullable: true],
                   skipped_rows_count: :number,
                   scan_values: 'Record<string, string[]>',
                   preflight_sample: 'Record<string, string> | null'

          attributes :preset

          attribute :options do |import|
            import.preferred_options.to_h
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
          attribute :scan, &:scan_summary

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
        end
      end
    end
  end
end
