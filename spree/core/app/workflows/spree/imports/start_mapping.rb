module Spree
  module Imports
    # Opens an uploaded file for mapping: reads its headers, picks a preset,
    # creates a mapping row per schema field and guesses which column feeds
    # which, then starts the file scan.
    #
    # A column is guessed in this order:
    # 1. the mapping of the last completed import with the same type and
    #    preset, when its file had the same headers, including the columns
    #    the merchant set to "not imported";
    # 2. the preset's aliases;
    # 3. a header equal to the field name.
    #
    # Reading the file is where a malformed CSV shows up, so the caller sees
    # the parse error from here rather than from a later step.
    #
    # Deliberately not guarded on `pending`: mappings are extended as columns
    # are discovered — the product importer re-runs this to pick up custom
    # field columns — and a second pass only fills fields it has not mapped.
    # `remap: true` guesses every field again, as when the preset changes.
    class StartMapping < Spree::Workflow
      include Spree::Imports::MappingColumns

      hooks :validate, :after_start_mapping

      # @param import [Spree::Import]
      # @param remap [Boolean] discard the current mapping and guess again
      # @return [Spree::ServiceModule::Result] value is the import
      def perform(import:, remap: false)
        super

        run_hooks :validate

        ApplicationRecord.transaction do
          step :detect_preset
          step :apply_previous_import
          step :build_mappings
          step :mark_mapping
          run_hooks :after_start_mapping
        end

        step :dispatch_scan
        success(import)
      end

      private

      def first_pass?
        import.status == 'pending'
      end

      # Only on the first pass: a merchant who cleared the preset meant it.
      def detect_preset
        return unless first_pass?

        import.preferred_preset = detected_preset&.key if import.preferred_preset.blank?
        # A migration should not notify integrations about every record, so
        # the switch starts off with a preset unless the caller set it. Never
        # for a seller, who cannot set it and whose file picks the preset.
        import.preferred_skip_events = import.preferred_preset.present? && import.seller_id.nil? if import.preferred_skip_events.nil?
      end

      # A seller cannot set options, so a preset asking for one with no
      # default is never picked for their file.
      def detected_preset
        candidates = Spree::ImportPreset.for_type(import.type)
        candidates = candidates.reject { |preset| preset.options.any? { |option| option[:required] && option[:default].nil? } } if import.seller_id
        Spree::ImportPreset.detect_for(import.type, import.csv_headers, candidates: candidates)
      end

      def apply_previous_import
        return unless first_pass? || remap

        @previous = matching_previous_import
        import.preferred_previous_import_id = @previous&.id
        return unless @previous

        # An option declared `carry_over: false` (one that sends email, say)
        # starts from its default on every import.
        carried_names = import.available_options.reject { |option| option[:carry_over] == false }.pluck(:name)
        carried = @previous.preferred_options.to_h.slice(*carried_names)
        import.preferred_options = carried.merge(import.preferred_options.to_h)
      end

      def build_mappings
        import.fill_option_defaults
        import.save!

        headers = import.csv_headers
        existing = import.mappings.index_by(&:schema_field)
        previous = @previous&.mappings&.index_by(&:schema_field) || {}
        aliases = import.preset_class&.columns_for(import, headers) || {}
        unavailable = Array(import.preset_class&.unavailable_fields(import)).map(&:to_s)
        guesses = {}
        built = []

        import.schema_fields.each do |field|
          name = field[:name]
          mapping = existing[name] || import.mappings.build(schema_field: name)
          next unless remap || mapping.new_record?

          built << mapping
          if unavailable.include?(name)
            # Decided, and left unmapped, whatever an earlier import did.
            guesses[name] = nil
            mapping.file_column = nil
          elsif previous.key?(name)
            guesses[name] = previous[name].file_column.presence
            mapping.file_column = guesses[name]
          else
            mapping.file_column = nil
          end
        end

        used = Set.new(import.mappings.map(&:file_column).compact)
        undecided = built.reject { |mapping| guesses.key?(mapping.schema_field) }

        undecided.each do |mapping|
          header = alias_header(Array(aliases[mapping.schema_field]), headers, used)
          header ||= exact_header(mapping, headers, used)
          mapping.file_column = header
          used << header if header
        end

        save_mapping_columns(built)
      end

      def alias_header(names, headers, used)
        names.each do |name|
          header = headers.find { |candidate| normalize(candidate) == normalize(name) }
          return header if header && used.exclude?(header)
        end
        nil
      end

      def exact_header(mapping, headers, used)
        header = mapping.try_to_auto_assign_file_column(headers)
        used.include?(header) ? nil : header
      end

      def normalize(header)
        header.to_s.downcase.strip
      end

      # The last completed import with the same type, preset and seller,
      # when its file had the same headers.
      def matching_previous_import
        previous = Spree::Import.where(store_id: import.store_id, seller_id: import.seller_id, type: import.type, status: 'completed').
                   where.not(id: import.id).order(created_at: :desc).first
        return unless previous
        return unless previous.preferred_preset.to_s == import.preferred_preset.to_s
        return unless readable_headers(previous)&.sort == import.csv_headers.sort

        previous
      end

      # A previous file that is gone or no longer parses is no template.
      def readable_headers(previous)
        previous.csv_headers
      rescue ActiveStorage::FileNotFoundError, ::CSV::MalformedCSVError, EncodingError
        nil
      end

      def mark_mapping
        failure(import) unless import.update(status: 'mapping')
      end

      def dispatch_scan
        Spree::Imports::ScanJob.start(import)
      end
    end
  end
end
