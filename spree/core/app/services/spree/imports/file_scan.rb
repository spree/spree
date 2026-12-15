module Spree
  module Imports
    # Streams an import's whole file once, before any row is created, for the
    # preflight summary: how many rows and groups it holds, how many records
    # it will create and how many already exist, the problems found, and one
    # sample record as Spree will write it. It also collects the distinct
    # values of the type's `scan_fields`.
    #
    # Values are read through the mapping and the preset's transform, as the
    # row processors read them. An import type with its own checks names a
    # subclass in `Spree::Import#scan_class`.
    class FileScan
      # Row numbers listed per problem; the count covers the rest.
      LISTED_ROWS = 10
      # Problems kept, and distinct values kept per scan field. The scan
      # result is stored on the import, so it stays small whatever the file.
      LISTED_PROBLEMS = 50
      LISTED_VALUES = 500
      EXISTING_BATCH_SIZE = 1000

      # @param import [Spree::Import]
      def initialize(import)
        @import = import
        @problems = {}
        # Keys and groups are counted through their hashes, and existing keys
        # are looked up a batch at a time while the file streams, so memory
        # grows by a number per distinct key rather than by the file.
        @seen_keys = Set.new
        @pending_keys = []
        @existing_count = 0
        @groups = Set.new
        @values = Hash.new { |hash, field| hash[field] = Set.new }
        @rows_count = 0
        @sample = nil
      end

      attr_reader :import

      # @return [Hash] the scan result stored in `Spree::Import#scan`
      def call
        mappings = import.mappings.mapped.to_a
        group_column = mappings.find { |mapping| mapping.schema_field == import.group_column }&.file_column

        import.attachment.open do |file|
          ::CSV.foreach(file.path, headers: true, col_sep: import.preferred_delimiter, encoding: 'UTF-8').with_index(1) do |csv_row, row_number|
            raw = csv_row.to_h
            attributes = mappings.to_h { |mapping| [mapping.schema_field, raw[mapping.file_column]] }
            scan_row(import.transform_row(attributes, raw), raw, row_number, group_column)
          end
        end

        result
      end

      protected

      # The schema field records are matched on, or nil when the type has none.
      #
      # @return [String, nil]
      def key_field
        nil
      end

      # Which of these keys (downcased) already belong to a record.
      #
      # @param keys [Array<String>]
      # @return [Integer]
      def count_existing(_keys)
        0
      end

      # Fields every row must fill. A type whose rows legitimately leave some
      # blank (a product's variant rows have no name) narrows it.
      #
      # @return [Array<String>]
      def required_row_fields
        import.required_fields - [key_field]
      end

      # Type-specific checks of one row.
      def inspect_row(_attributes, _row_number); end

      # Type-specific checks once every row has been read.
      def finish; end

      # The record as Spree will write it, for the preflight sample.
      #
      # @param attributes [Hash]
      # @return [Hash]
      def sample_record(attributes)
        attributes.compact_blank
      end

      # Notes a problem on a row.
      #
      # @param code [String] e.g. `duplicate_sku`
      # @param row_number [Integer, nil]
      # @param value [String, nil] what the problem is about, such as the SKU
      # @param field [String, nil]
      def add_problem(code, row_number: nil, value: nil, field: nil)
        key = [code, value, field]
        if !@problems.key?(key) && @problems.size >= LISTED_PROBLEMS
          @problems_truncated = true
          return
        end

        problem = @problems[key] ||= { 'code' => code, 'field' => field, 'value' => value, 'count' => 0, 'rows' => [] }
        problem['count'] += 1
        problem['rows'] << row_number if row_number && problem['rows'].size < LISTED_ROWS
      end

      def store
        import.store
      end

      private

      def scan_row(attributes, raw, row_number, group_column)
        @rows_count += 1
        @groups << raw[group_column].to_s.strip.downcase.hash if group_column && raw[group_column].present?
        import.class.scan_fields.each do |field|
          value = attributes[field].to_s.strip
          next if value.blank?

          @values[field].size < LISTED_VALUES ? @values[field] << value : @values_truncated = true
        end

        if key_field
          key = attributes[key_field].to_s.strip.downcase
          key.present? ? note_key(key) : add_problem('missing_key', row_number: row_number, field: key_field)
        end

        required_row_fields.each do |field|
          add_problem('required_blank', row_number: row_number, field: field) if attributes[field].blank?
        end

        inspect_row(attributes, row_number)
        @sample ||= sample_record(attributes) if key_field.nil? || attributes[key_field].present?
      end

      def note_key(key)
        return unless @seen_keys.add?(key.hash)

        @pending_keys << key
        flush_keys if @pending_keys.size >= EXISTING_BATCH_SIZE
      end

      def flush_keys
        @existing_count += count_existing(@pending_keys) if @pending_keys.any?
        @pending_keys = []
      end

      def result
        finish
        flush_keys
        existing = key_field ? @existing_count : nil

        {
          'status' => 'completed',
          'rows_count' => @rows_count,
          'groups_count' => import.group_column ? @groups.size : nil,
          'values' => @values.transform_values { |values| values.to_a.sort },
          'values_truncated' => @values_truncated == true,
          'preflight' => {
            'key_field' => key_field,
            'records_count' => key_field ? @seen_keys.size : @rows_count,
            'existing_count' => existing,
            'new_count' => existing && (@seen_keys.size - existing),
            'problems' => @problems.values.map { |problem| problem.merge('message' => problem_message(problem)) },
            'problems_truncated' => @problems_truncated == true,
            'sample' => @sample
          },
          'scanned_at' => Time.current.iso8601
        }
      end

      def problem_message(problem)
        field = problem['field'] && import.schema_fields.find { |schema_field| schema_field[:name] == problem['field'] }&.dig(:label)
        I18n.t("spree.import_preflight.#{problem['code']}", count: problem['count'], field: field || problem['field'],
                                                            value: problem['value'], default: problem['code'].humanize)
      end
    end
  end
end
