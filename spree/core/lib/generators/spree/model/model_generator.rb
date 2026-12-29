require "rails/generators/active_record/model/model_generator"

module Spree
  class ModelGenerator < ActiveRecord::Generators::ModelGenerator
    def self.source_paths
      [File.expand_path('templates', __dir__), *superclass.source_paths]
    end

    class_option :parent,
                 type: :string,
                 default: 'Spree.base_class',
                 desc: 'The parent class expression for the generated model'

    class_option :id_prefix,
                 type: :string,
                 desc: 'Prefix for prefixed IDs, lowercase letters only (default: the class name in lowercase, e.g. sizeguide for SizeGuide)'

    class_option :paranoid,
                 type: :boolean,
                 default: false,
                 desc: 'Enable acts_as_paranoid soft-delete (adds deleted_at column + index)'

    class_option :custom_fields,
                 type: :boolean,
                 default: false,
                 desc: 'Include Spree::HasCustomFields and Spree::Metadata concerns'

    # On by default so every new resource is observable from the moment it
    # exists — subscribers and webhooks both hang off these events, and a
    # model that publishes nothing is invisible to integrations.
    class_option :lifecycle_events,
                 type: :boolean,
                 default: true,
                 desc: 'Publish created/updated/deleted events'

    # Store scoping is the default because commerce records belong to a store:
    # catalog, configuration and orders are all per-store. Opt out with
    # --no-store-scoped only for genuinely global reference data (countries,
    # states, roles), which is rare enough to be the explicit case.
    class_option :store_scoped,
                 type: :boolean,
                 default: true,
                 desc: 'Scope the model to a store'

    desc 'Creates a new Spree model'

    # Rails has no syntax for a column default, so booleans take one in
    # braces, like `decimal{10,2}`: `active:boolean{true}`.
    BOOLEAN_WITH_DEFAULT = /\A(?<name>[^:]+):boolean\{(?<default>true|false)\}(?<index>:.*)?\z/

    # The boolean defaults come off the arguments before Thor stores them, so
    # the test and fixture hooks it invokes with those arguments can parse them.
    # The prefix is checked before any file is written, leaving nothing behind.
    def initialize(args = [], *rest)
      boolean_defaults = {}
      plain_args = args.map do |argument|
        match = argument.match(BOOLEAN_WITH_DEFAULT)
        next argument unless match

        boolean_defaults[match[:name]] = match[:default] == 'true'
        "#{match[:name]}:boolean#{match[:index]}"
      end
      super(plain_args, *rest)
      attributes.each { |attribute| attribute.attr_options[:default] = boolean_defaults[attribute.name] if boolean_defaults.key?(attribute.name) }
      return if id_prefix.match?(Spree::PrefixedId::PREFIX_FORMAT)

      raise Thor::Error, "--id-prefix must be lowercase letters only, with no underscores or digits (got #{id_prefix.inspect}), " \
                         'because a prefixed ID is read up to its first underscore. Pick a short one such as --id-prefix=sg.'
    end

    def create_module_file
      return
    end

    no_tasks do
      def id_prefix
        options[:id_prefix] || file_name.delete('^a-z')
      end

      def paranoid?
        options[:paranoid]
      end

      def custom_fields?
        options[:custom_fields]
      end

      def lifecycle_events?
        options[:lifecycle_events]
      end

      # Whether the record belongs to a store, however that reference got
      # there: the concern below, or a `store:references` the caller passed.
      # Uniqueness and indexes key off this, so a value stays unique within a
      # store rather than across the whole installation.
      def store_scoped?
        options[:store_scoped] || declares_store_reference?
      end

      # The concern is what adds `belongs_to :store`, so a model that already
      # declares one must not include it as well.
      def includes_store_concern?
        options[:store_scoped] && !declares_store_reference?
      end

      def declares_store_reference?
        attributes.any? { |attribute| attribute.name == 'store' }
      end

      def class_path
        ['spree']
      end

      def table_name
        "spree_#{super.delete_prefix('spree_')}"
      end

      # Resolution: explicit class hint in attribute spec → the customer or admin
      # user class for the columns named after them → Spree::<CamelCasedName>
      # default. The Rails attribute parser splits on `:` so explicit hints can
      # only be unqualified names; users needing a namespace edit the generated
      # belongs_to.
      def belongs_to_class_name_expr(attribute)
        account_class = account_class_for(attribute)
        return %("::\#{Spree.#{account_class}}") if account_class

        "'#{class_hint(attribute) || "Spree::#{attribute.name.camelize}"}'"
      end

      # A generated reference is required, so its row goes with the record it
      # points at. A polymorphic reference cannot have a constraint, and an app
      # can use its own tables for customers and admin users.
      def reference_options(attribute)
        return 'foreign_key: false, polymorphic: true' if attribute.polymorphic?

        class_names = referenced_class_names(attribute)
        klass = class_names.filter_map(&:safe_constantize).first
        key_type = referenced_key_type(klass)
        type = "type: :#{key_type}, " if key_type && key_type != :integer
        unless key_type
          say_status :warning, "Could not read the table of #{class_names.last}. Check the type of #{attribute.name} in the migration.", :yellow
        end
        return "#{type}foreign_key: false" if account_class_for(attribute) || account_class?(klass)

        table = klass.try(:table_name) || class_names.last.tableize.tr('/', '_')
        "#{type}foreign_key: { to_table: #{table.to_sym.inspect}, on_delete: :cascade }"
      end

      # Nothing when the table is missing or the database cannot be reached.
      def referenced_key_type(klass)
        klass.columns_hash[klass.primary_key]&.type if klass.try(:table_exists?)
      rescue ActiveRecord::ActiveRecordError
        nil
      end

      def account_class?(klass)
        klass.present? && [Spree.customer_class, Spree.admin_user_class].include?(klass)
      end

      # In the order the association looks them up from inside the Spree module.
      def referenced_class_names(attribute)
        account_class = account_class_for(attribute)
        return [Spree.public_send(account_class).to_s] if account_class

        hint = class_hint(attribute)
        hint ? ["Spree::#{hint}", hint.to_s] : ["Spree::#{attribute.name.camelize}"]
      end

      def class_hint(attribute)
        attribute.attr_options.keys.find { |key| key.to_s.match?(/\A(::)?[A-Z]/) }
      end

      def account_class_for(attribute)
        return if class_hint(attribute)

        case attribute.name.delete_suffix('_id')
        when 'user', 'customer' then :customer_class
        when 'admin_user', 'created_by', 'approver', 'canceler' then :admin_user_class
        end
      end

      # Booleans default to false, so a record created without one is valid.
      def column_default_for(attribute)
        return unless attribute.type == :boolean

        attribute.attr_options.fetch(:default, false).inspect
      end
    end
  end
end
