require 'csv'

module Spree
  class Import < Spree.base_class
    has_prefix_id :imp

    include Spree::NumberIdentifier
    has_spree_number prefix: 'IM'

    # Where the downloadable example CSVs are served from — see `sample_csv_url`.
    #
    # Pinned to the installed version's tag rather than `main`: whether a type
    # *has* an example is answered by the local `db/sample_data`, so pointing
    # elsewhere would let a released install link to a newer, incompatible
    # schema (or a file that has since been removed). A development version is
    # never tagged, so it reads `main`, the code it tracks.
    SAMPLE_DATA_BASE_URL_TEMPLATE =
      'https://raw.githubusercontent.com/spree/spree/%{ref}/spree/core/db/sample_data'.freeze

    # How much of the file the mapping screen reads for its headers and
    # example row, so listing imports never downloads whole files.
    CSV_PREVIEW_BYTES = 64.kilobytes

    publishes_lifecycle_events
    publishes_events :completed, :progress

    # Set event prefix for all Import subclasses
    # This ensures Spree::Imports::Products publishes 'import.create' not 'products.create'
    self.event_prefix = 'import'

    include Spree::SingleStoreResource

    #
    # Associations
    #
    # Which marketplace this import belongs to, and — when a seller ran it —
    # whose it is. A null seller means the operator's own, which is what lets
    # one store-scoped list carry both (see `Spree::Export`, the same pair).
    #
    # `with_deleted` because a seller is soft-deleted and their import history
    # has to stay readable afterwards; an operator debugging a departed
    # seller's catalog is exactly when it matters.
    belongs_to :seller, -> { with_deleted }, class_name: 'Spree::Seller', optional: true
    belongs_to :user, class_name: Spree.admin_user_class.to_s, optional: true
    has_many :mappings, class_name: 'Spree::ImportMapping', dependent: :destroy, inverse_of: :import
    alias import_mappings mappings
    has_many :rows, class_name: 'Spree::ImportRow', dependent: :destroy_async, inverse_of: :import
    alias import_rows rows

    #
    # Validations
    #
    validates :user, :type, presence: true
    validates :attachment, presence: true, unless: -> { Rails.env.test? }
    validate :ensure_whitelisted_type
    validate :ensure_attachment_content_type
    validate :ensure_attachment_size
    validate :ensure_header_fits_preview, on: :create
    validate :ensure_seller_belongs_to_store
    # Only when they change: an import in flight whose preset was since
    # unregistered must still be able to move to its next status.
    validate :ensure_known_preset, :ensure_valid_options, if: :will_save_change_to_preferences?

    #
    # Ransack configuration
    #
    self.whitelisted_ransackable_attributes = %w[number type status seller_id]
    search_by :number
    # Lets an operator filter their list by who ran the job — the seller's
    # name, not an id they would have to look up first.
    self.whitelisted_ransackable_associations = %w[seller]

    #
    # Scopes
    #
    # `for_store` comes from Spree::SingleStoreResource and now includes a
    # store's sellers' imports, which is what puts them in the operator's list.
    scope :for_seller, ->(seller) { where(seller_id: seller) }
    # The operator's own, as opposed to those their sellers ran.
    scope :first_party, -> { where(seller_id: nil) }

    #
    # Attachments
    #
    has_one_attached :attachment, service: Spree.private_storage_service_name
    signed_id_attachments :attachment

    #
    # Status
    #
    # No state machine — the pipeline's steps are the Spree::Imports workflows
    # (docs/plans/6.0-service-workflows.md), which is also what let the row
    # dispatch stop tiptoeing around a transition's transaction.
    include Spree::HasStatus
    has_status :pending, :mapping, :completed_mapping, :processing, :completed, :failed,
               default: :pending

    #
    # Preferences
    #
    preference :delimiter, :string, default: ','
    exposes_preferences :delimiter
    # Run the pipeline in-process instead of enqueuing it. For rake tasks, seeds
    # and the console, where the caller needs the data to exist when the call
    # returns and there may be no worker attached. Never set it from a request:
    # a large CSV blocks for minutes.
    #
    # A preference, not a virtual attribute, so it survives the `Import.find`
    # each processing job does — otherwise every job would have to take (and
    # forward) an `inline:` argument.
    preference :inline, :boolean, default: false
    # Suppress the events the *rows* publish — a `product.created` per imported
    # product, plus `import_row.*`. The import's own `import.*` events still
    # fire: a handful per import is useful, thousands from a seeded catalog are
    # not.
    #
    # For seeding demo or sample data, where subscribers would otherwise deliver
    # webhooks and analytics for a catalog nobody actually created. A preference
    # rather than a virtual attribute because the processing jobs each reload
    # the record, so it has to outlive the enqueue. Independent of `inline`: a
    # background import can still be silent, and an inline one observed.
    #
    # Blank until mapping starts, which turns it on for an import with a
    # preset (a migration) and off otherwise, unless the caller set it.
    preference :skip_events, :boolean, default: nil, nullable: true
    # Absolute URL of the dashboard's imports view, captured at create and
    # validated against the store's allowed origins — the import-done email
    # links back to it. Blank for legacy-admin or app-created imports.
    preference :results_url, :string, default: nil
    # The platform export this file came from (`shopify`), or blank. Picked by
    # detection when mapping starts unless the caller named one.
    preference :preset, :string, default: nil
    # Values the file cannot carry, such as the currency of a products file,
    # declared by the import type (`import_options`) and its preset
    # (`ImportPreset.options`).
    preference :options, :hash, keys: :string, values: :string, default: {}
    # Off: a row matching a record that already existed is skipped and
    # reported instead of updating it. Each processor decides what matching
    # means, through `RowProcessors::Base#skip_existing!`.
    preference :update_existing, :boolean, default: true
    # The import whose mapping and options this one started from.
    preference :previous_import_id, :integer, default: nil, nullable: true
    exposes_preferences :preset, :options, :skip_events, :update_existing

    # A string preference reads a cleared value as "".
    def preset
      preferred_preset.presence
    end

    # Options every import of the type takes, in the shape
    # `{ name:, type:, required:, default:, choices: }`. `type` is `:string`,
    # `:boolean`, `:currency` or `:select`; `default:` is a value or a lambda
    # taking the import.
    class_attribute :import_options, default: [], instance_writer: false
    # Schema fields whose distinct values the file scan collects, such as an
    # order's `payment_gateway`. Read them with `scanned_values`.
    class_attribute :scan_fields, default: [], instance_writer: false

    # Publicly downloadable example CSV for this import's type, or nil when the
    # type has no sample file. Resolved from the `type` column rather than the
    # instance's class, so it works on a record built as the base
    # `Spree::Import` with `type` assigned (which is how the admin's new-import
    # form builds it).
    #
    # @return [String, nil]
    def sample_csv_url
      self.class.available_types.find { |klass| klass.to_s == type.to_s }&.sample_csv_url
    end

    # Header-only CSV for this import's schema — the blank counterpart to
    # `sample_csv_url`. One line, so callers can inline it (e.g. as a `data:`
    # URI) instead of round-tripping to the server for it.
    #
    # @return [String]
    def template_csv
      ::CSV.generate_line(schema_fields.map { |field| field[:name] })
    end

    # Suggested filename for `template_csv`, e.g. "products_import_template.csv".
    #
    # @return [String]
    def template_csv_filename
      "#{self.class.api_type_for(type)}_import_template.csv"
    end

    # Returns true if the import has more rows than the large import threshold.
    # Large imports skip per-row UI broadcasts and use bulk processing.
    # @return [Boolean]
    def large_import?
      rows_count >= Spree::Config[:large_import_threshold]
    end

    # Returns the schema field name used to group rows for parallel processing.
    # Rows sharing the same value in this field are processed together in one job.
    # Returns nil for imports where rows are independent (default — batched in chunks).
    # @return [String, nil]
    def group_column
      nil
    end

    # @deprecated Call the Spree::Imports workflows — removed in 6.3.
    def start_mapping!
      Spree::Deprecation.warn(
        'Spree::Import#start_mapping! is deprecated and will be removed in Spree 6.3. Call Spree.import_start_mapping_workflow instead.'
      )
      run_pipeline_workflow(Spree.import_start_mapping_workflow)
    end

    # @deprecated Call Spree.import_complete_mapping_workflow — removed in 6.3.
    def complete_mapping!
      Spree::Deprecation.warn(
        'Spree::Import#complete_mapping! is deprecated and will be removed in Spree 6.3. Call Spree.import_complete_mapping_workflow instead.'
      )
      run_pipeline_workflow(Spree.import_complete_mapping_workflow)
    end

    # @deprecated Call Spree.import_start_processing_workflow — removed in 6.3.
    def start_processing!
      Spree::Deprecation.warn(
        'Spree::Import#start_processing! is deprecated and will be removed in Spree 6.3. Call Spree.import_start_processing_workflow instead.'
      )
      run_pipeline_workflow(Spree.import_start_processing_workflow)
    end

    # @deprecated Call Spree.import_complete_workflow — removed in 6.3.
    def complete!
      Spree::Deprecation.warn('Spree::Import#complete! is deprecated and will be removed in Spree 6.3. Call Spree.import_complete_workflow instead.')
      run_pipeline_workflow(Spree.import_complete_workflow)
    end

    # @deprecated Set the status — removed in 6.3. Failure was never a step of
    #   its own; the controller records the parse error directly.
    def fail!
      Spree::Deprecation.warn('Spree::Import#fail! is deprecated and will be removed in Spree 6.3. Write the status instead.')
      update!(status: 'failed')
    end

    # @deprecated Call Spree.import_retry_failed_rows_workflow — removed in 6.3.
    #   Returns false when there is nothing to retry, as the guarded event did.
    def retry_failed_rows
      Spree::Deprecation.warn(
        'Spree::Import#retry_failed_rows is deprecated and will be removed in Spree 6.3. Call Spree.import_retry_failed_rows_workflow instead.'
      )
      Spree.import_retry_failed_rows_workflow.call(import: self).success?
    end

    # Returns true if the import is processing or completed mapping
    # @return [Boolean]
    def processing?
      ['processing', 'completed_mapping'].include?(status)
    end

    # Returns true if the import is complete
    # @return [Boolean]
    def complete?
      status == 'completed'
    end

    # Imports are deletable only while no processing jobs can be in flight —
    # ProcessJob/ProcessGroupJob re-load the record mid-run.
    # @return [Boolean]
    def can_be_deleted?
      %w[pending mapping completed failed].include?(status)
    end

    # Per-status row counts for API status payloads, memoized so one request
    # issues a single grouped COUNT instead of one per status — and, on a
    # lazily preloaded list, one for every import of the list.
    # @return [Hash{String => Integer}]
    def rows_status_counts
      return @rows_status_counts if @rows_status_counts

      siblings = lazy_preload_context&.records&.grep(Spree::Import)
      return @rows_status_counts = rows.group(:status).count if siblings.blank?

      counts = Spree::ImportRow.where(import_id: siblings.map(&:id)).group(:import_id, :status).count
      siblings.each do |import|
        import.preloaded_rows_status_counts = counts.each_with_object({}) do |((import_id, status), count), by_status|
          by_status[status] = count if import_id == import.id
        end
      end
      @rows_status_counts
    end

    # Public API name for the +results_url+ preference (read/write symmetry).
    # String preferences round-trip nil as "" — normalize blank to nil.
    def results_url
      preferred_results_url.presence
    end

    def results_url=(value)
      self.preferred_results_url = value
    end

    # URL of the wizard/results view for this import — the caller-provided
    # +results_url+ with the wizard's `?import=` param appended (a no-op for
    # the legacy admin's show URL, whose path already identifies the import).
    # Nil when the preference is absent; the mailer then renders no link.
    # @return [String, nil]
    def results_page_url
      return if preferred_results_url.blank?

      uri = URI.parse(preferred_results_url)
      params = URI.decode_www_form(uri.query.to_s)
      params << ['import', prefixed_id]
      uri.query = URI.encode_www_form(params)
      uri.to_s
    rescue URI::InvalidURIError
      nil
    end

    # First data row as { header => value }, reading a single line of the
    # attached CSV — used by the mapping UI to show example values.
    # @return [Hash]
    def sample_row
      return {} if csv_preview.blank?

      row = ::CSV.new(csv_preview, headers: true, col_sep: preferred_delimiter).first
      row&.to_h || {}
    rescue ::CSV::MalformedCSVError, EncodingError
      {}
    end

    # Returns the model class for the import
    # @return [Class]
    def model_class
      if type == 'Spree::Imports::Customers'
        Spree.customer_class
      else
        "Spree::#{type.demodulize.singularize}".safe_constantize
      end
    end

    # Returns the import schema for the import
    # @return [Spree::ImportSchema]
    def import_schema
      "Spree::ImportSchemas::#{type.demodulize}".safe_constantize.new
    end

    # Returns the row processor class for the import
    # @return [Class]
    def row_processor_class
      "Spree::ImportRowProcessors::#{type.demodulize.singularize}".safe_constantize
    end

    # Returns the fields for the import schema
    # If model supports custom_fields, it will include the custom_field definitions for this model
    # @return [Array<Hash>]
    def schema_fields
      base_fields = import_schema.fields
      base_fields = base_fields.reject { |field| Array(row_processor_class.try(:seller_withheld_fields)).include?(field[:name]) } if seller.present?

      # Dynamically add custom_field definitions if the model supports custom_fields
      if model_class_supports_custom_fields?
        custom_field_fields = custom_field_definitions_for_model.map do |definition|
          {
            name: definition.csv_header_name,
            label: definition.label
          }
        end
        base_fields + custom_field_fields
      else
        base_fields
      end
    end

    # Returns the file columns that are not mapped
    # @return [Array<String>]
    def unmapped_file_columns
      csv_headers.reject { |header| mappings.mapped.exists?(file_column: header) }
    end

    # Returns the required fields for the import schema
    # @return [Array<String>]
    def required_fields
      import_schema.required_fields
    end

    # Returns the mapped fields for the import schema
    # @return [Array<String>]
    def mapped_fields
      @mapped_fields ||= mappings.mapped.where(schema_field: required_fields)
    end

    # Returns true if the mapping is done
    # @return [Boolean]
    def mapping_done?
      mapped_fields.count == required_fields.count && missing_options.empty?
    end

    # Points schema fields at file columns. A column moving from one field to
    # another is cleared first, so it is not refused as taken by a row saved
    # later in the same pass.
    #
    # @param entries [Array<Hash>] `{ schema_field:, file_column: }`, nil unmaps
    # @return [Boolean] whether any mapping changed
    def assign_mappings!(entries)
      rows = mappings.index_by(&:schema_field)
      changed = Array(entries).filter_map do |entry|
        entry = entry.to_h.with_indifferent_access
        mapping = rows[entry[:schema_field].to_s]
        next unless mapping

        mapping.file_column = entry[:file_column].presence
        mapping if mapping.file_column_changed?
      end
      return false if changed.empty?

      transaction do
        mappings.where(id: changed.map(&:id)).update_all(file_column: nil)
        changed.each(&:save!)
      end
      mappings.reload
      true
    end

    # @return [Class, nil] the preset class named by `preset`
    def preset_class
      Spree::ImportPreset.find_for(type, preset)
    end

    # @return [Spree::ImportPreset, nil]
    def preset_instance
      return @preset_instance if defined?(@preset_instance) && @preset_instance&.class == preset_class

      @preset_instance = preset_class&.new(options: preferred_options)
    end

    # Applies the preset's transform to one row's mapped attributes.
    #
    # @param attributes [Hash{String => String}]
    # @param raw_row [Hash{String => String}]
    # @return [Hash{String => String}]
    def transform_row(attributes, raw_row)
      preset_instance ? preset_instance.transform(attributes, raw_row) : attributes
    end

    # The type's options and its preset's, with defaults resolved. A preset's
    # entry replaces the type's entry of the same name.
    #
    # @return [Array<Hash>]
    def available_options
      declared = (self.class.import_options + Array(preset_class&.options)).reverse.uniq { |option| option[:name].to_s }.reverse
      declared.map do |option|
        default = option[:default].respond_to?(:call) ? option[:default].call(self) : option[:default]
        option.merge(name: option[:name].to_s, type: (option[:type] || :string).to_sym, required: option[:required] == true, default: default)
      end
    end

    # The options with their labels and current values, as the API and the
    # agent tools describe them.
    #
    # @return [Array<Hash>]
    def option_descriptions
      available_options.map do |option|
        name = option[:name]
        {
          name: name,
          type: option[:type].to_s,
          required: option[:required],
          label: I18n.t("spree.import_options.#{name}.label", default: name.humanize),
          help: I18n.t("spree.import_options.#{name}.help", default: nil),
          choices: option[:choices]&.map { |choice| { value: choice.to_s, label: option_choice_label(name, choice) } },
          default: option[:default]&.to_s,
          value: preferred_options.to_h[name]
        }
      end
    end

    # One option's value, cast by its declared type.
    #
    # @param name [String, Symbol]
    # @return [Object, nil]
    def option(name)
      declared = available_options.find { |option| option[:name] == name.to_s }
      value = preferred_options.to_h[name.to_s]
      value = declared[:default] if value.nil? && declared
      return value.to_s.strip.upcase.presence if declared && declared[:type] == :currency
      return ActiveModel::Type::Boolean.new.cast(value) if declared && declared[:type] == :boolean

      value
    end

    # Required options with no value yet.
    #
    # @return [Array<String>]
    def missing_options
      available_options.select { |option| option[:required] && option(option[:name]).blank? }.pluck(:name)
    end

    # Writes each option's default where it has no value, so the stored
    # options say what the import will use.
    def fill_option_defaults
      values = preferred_options.to_h.dup
      available_options.each do |option|
        next if values.key?(option[:name]) || option[:default].nil?

        values[option[:name]] = option[:default].to_s
      end
      self.preferred_options = values
    end

    # @return [Spree::Import, nil]
    def previous_import
      return if preferred_previous_import_id.blank?

      Spree::Import.where(store_id: store_id).find_by(id: preferred_previous_import_id)
    end

    # Distinct values of a schema field across the whole file, collected by
    # the file scan for the fields in `scan_fields`.
    #
    # @param field [String]
    # @return [Array<String>]
    def scanned_values(field)
      Array(scan.to_h.dig('values', field.to_s))
    end

    # The file scan's status and preflight counts, or nil before any scan.
    #
    # @return [Hash, nil]
    def scan_summary
      return if scan.blank?

      preflight = scan['preflight'].to_h
      {
        status: scan['status'], error: scan['error'], rows_count: scan['rows_count'], groups_count: scan['groups_count'],
        key_field: preflight['key_field'], records_count: preflight['records_count'],
        new_count: preflight['new_count'], existing_count: preflight['existing_count']
      }
    end

    # The class that scans this import's file for its preflight summary.
    #
    # @return [Class]
    def scan_class
      Spree::Imports::FileScan
    end

    # Returns the display name for the import
    # @return [String]
    def display_name
      "#{self.class.model_name.human(count: 2)} #{number}"
    end

    # Returns the headers of the csv file
    # @return [Array<String>]
    def csv_headers
      return [] if csv_preview.blank?

      @csv_headers ||= ::CSV.parse_line(csv_preview, col_sep: preferred_delimiter)
    end

    # The start of the file, cut after its last whole line, cached by the
    # stored file it was read from. Enough for the headers and an example row.
    # @return [String, nil]
    def csv_preview
      return @csv_preview if defined?(@csv_preview)
      return @csv_preview = nil unless attachment.attached?

      blob = attachment.blob
      return @csv_preview = '' if blob.byte_size.to_i.zero?

      @csv_preview = Rails.cache.fetch(['spree/import_csv_preview', store_id, blob.key, CSV_PREVIEW_BYTES]) do
        prefix = blob.download_chunk(0...CSV_PREVIEW_BYTES).b
        next prefix.force_encoding('UTF-8') if prefix.bytesize < CSV_PREVIEW_BYTES

        # Cut by byte offset, so a multibyte character is never split. A header
        # line longer than the preview reads as no header at all, never as
        # truncated column names; the import refuses such a file.
        last_newline = prefix.rindex("\n")
        last_newline ? prefix.byteslice(0, last_newline + 1).force_encoding('UTF-8') : ''
      end
    end

    # @deprecated Read `csv_preview`, or `attachment.open` for the whole file. Removed in 6.4.
    # @return [String]
    def attachment_file_content
      Spree::Deprecation.warn(
        'Spree::Import#attachment_file_content is deprecated and will be removed in Spree 6.4. ' \
        'Read #csv_preview, or #attachment.open for the whole file.'
      )
      @attachment_file_content ||= attachment.attached? ? attachment.blob.download&.force_encoding('UTF-8') : nil
    end

    # Who ran this import — the seller when one did, otherwise the store.
    #
    # @deprecated Read `seller` and `store` — removed in 6.3. Kept because the
    #   polymorphic `owner` shipped in 5.6 and the v3 serializer still emits
    #   `owner_type`/`owner_id` from it.
    # @return [Spree::Seller, Spree::Store]
    def owner
      seller || store
    end

    # @deprecated Assign `seller:` or `store:` — removed in 6.3.
    def owner=(record)
      Spree::Deprecation.warn('Spree::Import#owner= is deprecated and will be removed in Spree 6.3. Assign seller: or store: instead.')

      case record
      when Spree::Seller
        self.seller = record
        self.store = record.store
      else
        self.seller = nil
        self.store = record
      end
    end

    # The ability the row processors scope-fetch through.
    #
    # Built against whoever ran the import, because that is where the importing
    # user holds their roles: a marketplace seller's staff hold theirs on the
    # `Spree::Seller`, never on the store, so an ability resolved against the
    # store compiles no rules at all and every scope-fetch through it comes
    # back empty.
    #
    # @return [Spree::Ability]
    def current_ability
      @current_ability ||= Spree.ability_class.new(user, { store: store, resource: seller || store })
    end

    # Per-instance cache shared by row processors within a single processing job.
    # Group jobs funnel every row through the same Import instance, so lookups of
    # shared records (tax/shipping categories, option types, custom_field definitions)
    # resolve once per job instead of once per row.
    # @return [Hash]
    def row_lookup_cache
      @row_lookup_cache ||= {}
    end

    def event_serializer_class
      'Spree::Api::V3::ImportSerializer'.safe_constantize
    end

    class << self
      # Returns the available types for the import
      # @return [Array<Class>]
      def available_types
        Spree.import_types
      end

      # Returns the available models for the import
      # @return [Array<Class>]
      def available_models
        available_types.map(&:model_class)
      end

      # Returns the type for the model
      # @return [Class]
      def type_for_model(model)
        available_types.find { |type| type.model_class.to_s == model.to_s }
      end

      # Admin API scope family gating this import type — an import is a bulk
      # write, so an API key needs `write_<required_scope>` to create and
      # manage it. Derived from the class name (Spree::Imports::Customers =>
      # :customers); override in subclasses gated by a different scope.
      # Returns nil on the base class, so unmapped types are only accessible
      # to write_all keys.
      #
      # @return [Symbol, nil]
      def required_scope
        return nil if self == Spree::Import

        to_s.demodulize.underscore.to_sym
      end

      # Publicly downloadable example CSV for this import type — the same file
      # `rake spree:load_sample_data` feeds through this very pipeline, so it is
      # a working example rather than a hand-maintained sample that can drift
      # from the schema.
      #
      # Whether a type *has* an example is answered by `db/sample_data` itself,
      # so adding or removing a CSV there needs no change here; a type with no
      # sample file returns nil and the UI omits the link. The URL is pinned to
      # the installed version's tag so the file served always matches the schema
      # that check was made against.
      #
      # @return [String, nil]
      def sample_csv_url
        return nil if self == Spree::Import
        return nil unless Spree::Core::Engine.root.join('db', 'sample_data', sample_csv_filename).exist?

        [sample_data_base_url, sample_csv_filename].join('/')
      end

      # @return [String]
      def sample_data_base_url
        ref = Spree.version.end_with?('.dev') ? 'refs/heads/main' : "refs/tags/v#{Spree.version}"
        format(SAMPLE_DATA_BASE_URL_TEMPLATE, ref: ref)
      end

      # eg. Spree::Imports::ProductTranslations => "product_translations.csv"
      # @return [String]
      def sample_csv_filename
        "#{api_type}.csv"
      end

      # eg. Spree::Imports::Orders => Spree::Order
      def model_class
        return Spree.customer_class if to_s == 'Spree::Imports::Customers'

        klass = "Spree::#{to_s.demodulize.singularize}".safe_constantize

        raise NameError, "Missing model class for #{self}" unless klass

        klass
      end
    end

    protected

    def preloaded_rows_status_counts=(counts)
      @rows_status_counts = counts
    end

    private

    # Mirrors the machine's bang events: an illegal move raised.
    def run_pipeline_workflow(workflow)
      result = workflow.call(import: self)

      if result.failure?
        # ResultError#to_s unwraps an ActiveModel::Errors into its full
        # messages; its `value` would inspect the object into the message.
        errors.add(:base, result.error.to_s)
        raise ActiveRecord::RecordInvalid, self
      end

      true
    end

    # A seller can only run imports for the marketplace they belong to. Without
    # this a payload naming another store's seller would file the import under
    # a store that seller has no standing in.
    def ensure_seller_belongs_to_store
      return if seller.blank? || store.blank?
      return if seller.store_id == store_id

      errors.add(:seller, :invalid)
    end

    def option_choice_label(name, choice)
      I18n.t("spree.import_options.#{name}.choices.#{choice}", default: choice.to_s.humanize)
    end

    def ensure_known_preset
      return if preferred_preset.blank? || preset_class.present?

      errors.add(:preset, :inclusion)
    end

    def ensure_valid_options
      values = preferred_options.to_h
      available_options.each do |option|
        value = values[option[:name]]
        next if value.blank?

        valid = case option[:type]
                when :currency then ::Money::Currency.find(value.to_s.strip).present?
                when :select then Array(option[:choices]).map(&:to_s).include?(value.to_s)
                when :boolean then %w[true false 1 0].include?(value.to_s)
                else true
                end
        errors.add(:options, :invalid_option, name: option[:name], value: value) unless valid
      end
      unknown = values.keys - available_options.pluck(:name)
      errors.add(:options, :unknown_option, names: unknown.join(', ')) if unknown.any?
    end

    def ensure_whitelisted_type
      return if type.blank?

      allowed = self.class.available_types.map(&:to_s)
      errors.add(:type, :inclusion) unless allowed.include?(type)
    end

    def ensure_attachment_content_type
      return if attachment.blank?

      errors.add(:attachment, :content_type) unless attachment.content_type.in?(%w[text/csv])
    end

    def ensure_header_fits_preview
      # Only a stored file can be read; one attached from an IO uploads on save.
      return unless attachment.attached? && attachment.blob.persisted? && attachment.blob.byte_size.to_i >= CSV_PREVIEW_BYTES
      return if csv_preview.present?

      errors.add(:attachment, I18n.t('spree.import_header_too_long', size: ActiveSupport::NumberHelper.number_to_human_size(CSV_PREVIEW_BYTES)))
    end

    def ensure_attachment_size
      return unless attachment.attached?

      limit = Spree::Config.max_import_file_size
      return if attachment.blob.byte_size <= limit

      errors.add(:attachment, :less_than_or_equal_to, count: ActiveSupport::NumberHelper.number_to_human_size(limit))
    end

    # Offered only where the row processor writes them, so a template never
    # holds columns the import would drop. A seller's import drops them all.
    def model_class_supports_custom_fields?
      return false if seller.present?
      return false unless model_class.present?
      return false unless row_processor_class.try(:writes_custom_fields)

      model_class.included_modules.include?(Spree::HasCustomFields)
    end

    def custom_field_definitions_for_model
      return [] unless model_class.present?

      # `store` is assigned at before_validation, so the unsaved import the
      # template CSV is built on has none yet.
      (store || Spree::Current.store).custom_field_definitions.for_resource_type(model_class.name)
    end
  end
end
