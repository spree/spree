module Spree
  module AgentTools
    # What an import still needs mapped: the file's own column headings, the
    # Spree fields available, and which of those are required.
    #
    # This is the half of the mapping problem a computer cannot do. Deciding
    # that a column headed "Retail Price (inc VAT)" is the price field is
    # judgement about messy human spreadsheets — exactly what the model is
    # for — but it can only judge from the real vocabulary, so this hands it
    # the schema rather than letting it guess field names.
    class DescribeImportMapping < Spree::AgentTools::ImportTool
      tool_name 'describe_import_mapping'
      title 'Describe an import mapping'
      description "List an import's unmapped file columns and the Spree fields they can " \
                  'map onto, so you can propose a mapping. Call this before ' \
                  'propose_import_mapping.'
      # Gated per import in `call`, on the scope of the resource being
      # imported: the response carries a row of the uploaded file.
      permission nil

      param :id, description: 'Import id or number. Omit for the most recent import awaiting mapping.',
                 required: false

      def call(id: nil)
        import = find_import(id, status: 'mapping')
        return { error: 'No import is waiting to be mapped.' } if import.nil?

        refusal = unauthorized_import(import)
        return refusal if refusal

        {
          id: import.prefixed_id,
          number: import.number,
          status: import.status,
          file_columns: import.csv_headers,
          unmapped_file_columns: import.unmapped_file_columns,
          spree_fields: describe_fields(import),
          already_mapped: current_mapping(import),
          sample_row: import.sample_row,
          **payment_providers(import)
        }.compact
      end

      def summary(arguments)
        'Read the import file layout'
      end

      private

      # Name, human label and whether it must be filled — the model needs all
      # three to explain its choices and to know what it cannot leave out.
      #
      # Read from `schema_fields`, which is what a mapping is validated
      # against: it adds the model's custom-field definitions to the schema's
      # own list. Describing the schema alone would accept a custom field on
      # write while never telling the model it exists.
      def describe_fields(import)
        Array(import.schema_fields).map do |field|
          {
            field: field[:name],
            label: field[:label],
            required: field[:required] == true
          }
        end
      end

      # An orders import also waits for each payment provider in the file to
      # be mapped onto a store payment method, or to record only.
      def payment_providers(import)
        return {} unless import.respond_to?(:payment_gateways)

        {
          payment_providers: import.payment_gateway_values,
          unmapped_payment_providers: import.unmapped_payment_gateways,
          payment_methods: payment_methods(import)
        }.compact
      end

      # Only for a caller who may read payment methods through the Admin API.
      def payment_methods(import)
        return unless context.holds?('read_payments') || context.holds?('read_settings')

        import.store.payment_methods.listed.active.map { |method| { id: method.prefixed_id, name: method.name } }
      end

      def current_mapping(import)
        mapped = import.mappings.mapped
        return if mapped.empty?

        mapped.to_h { |mapping| [mapping.schema_field, mapping.file_column] }
      end
    end
  end
end
