# frozen_string_literal: true

require_relative '../model/model_generator'

module Spree
  # spree:api_resource — scaffold a complete v3-conformant API resource on
  # top of `spree:model`.
  #
  #   bin/rails g spree:api_resource Brand name:string:uniq active:boolean --writable
  #
  # Inherits from Spree::ModelGenerator (model + migration with Spree
  # conventions: prefixed IDs, spree_-prefixed tables, null: false, optional
  # acts_as_paranoid + Spree::HasCustomFields). Adds on top:
  #
  #   - Store + Admin controllers     (managed — overwrite on re-run)
  #   - Store + Admin serializers     (managed — overwrite on re-run)
  #   - Controller specs              (managed — overwrite on re-run)
  #   - Routes                        (idempotent inject between sentinels)
  #   - Permission scope + label      (idempotent inject; locale owned-once)
  #
  # Owned-once contract: if the model file already exists, the generator
  # leaves it (and the migration) alone — domain code is yours after
  # creation. Re-running adds/updates API surfaces only.
  #
  # TypeScript types and Zod schemas regenerate automatically via the
  # Lefthook pre-commit hook when a serializer file is staged.
  #
  # See docs/plans/spree-dev-cli-and-generators.md (Track 3) for the
  # owned-once / managed-forever / append-only contract.
  class ApiResourceGenerator < Spree::ModelGenerator
    # The fixture a reference to one of Spree's models points at in the
    # generated specs (spree/testing_support/record_fixtures).
    CATALOG_FIXTURES = {
      'Spree::Product' => 'spree_products(:shirt)',
      'Spree::Variant' => 'spree_variants(:shirt)',
      'Spree::Customer' => 'spree_customers(:jane)',
      'Spree::AdminUser' => 'spree_admin_users(:admin)',
      'Spree::Seller' => 'spree_sellers(:northwind)',
      'Spree::StockLocation' => 'spree_stock_locations(:warehouse)'
    }.freeze
    ORDER_FIXTURES = {
      'Spree::Cart' => 'spree_carts(:filled)',
      'Spree::Order' => 'spree_orders(:placed)'
    }.freeze

    # API-specific templates live alongside this generator. Parent's
    # templates (model.rb.tt, create_table_migration.rb.tt) are inherited
    # via Spree::ModelGenerator.source_paths.
    def self.source_paths
      [File.expand_path('templates', __dir__), *superclass.source_paths]
    end

    class_option :store,
                 type: :boolean,
                 default: true,
                 desc: 'Generate Store API controller + serializer'

    class_option :admin,
                 type: :boolean,
                 default: true,
                 desc: 'Generate Admin API controller + serializer'

    class_option :store_name,
                 type: :string,
                 desc: 'Expose Store API under a different name (e.g. Brand → Discount)'

    class_option :writable,
                 type: :boolean,
                 default: false,
                 desc: 'Make the Store API writable (create/update/destroy)'

    class_option :skip_routes,
                 type: :boolean,
                 default: false,
                 desc: "Don't inject routes into spree/api/config/routes.rb"

    class_option :permission_group,
                 type: :string,
                 default: 'catalog',
                 desc: 'Permission picker group for the read_/write_ keys (orders, catalog, customers, settings, …)'

    class_option :skip_specs,
                 type: :boolean,
                 default: false,
                 desc: "Don't generate controller specs"

    # api_resource generates its own controller specs, so we remove the parent's
    # spec hook. Otherwise Rails would invoke rspec (boots Rails →
    # PendingMigrationError on the freshly-created migration; or "[not found]"
    # warning on re-runs).
    remove_hook_for :test_framework

    # Re-runs are part of the contract (owned-once gating skips the model
    # and migration). Rails' NamedBase collision check would otherwise abort
    # the second run with "Spree::Brand is already used in your application".
    class_option :skip_collision_check, type: :boolean, default: true, desc: false

    desc 'Creates a new Spree API resource'

    # --- Owned-once gating ---
    #
    # Thor's parent commands run BEFORE subclass commands (commands merge
    # from superclass first). So we can't snapshot model existence in a
    # subclass action and have parent's create_model_file see it. We
    # capture state in initialize, before any action runs.

    def initialize(*args)
      super
      @model_existed_before_run = File.exist?(File.join(destination_root, model_file_destination))
    end

    # Override parent: skip if the model file already exists. Re-running
    # never overwrites domain code.
    def create_model_file
      if @model_existed_before_run
        say_status :skip, "model #{model_file_destination} (owned-once; already exists)", :yellow
        return
      end
      super
    end

    # Override parent: skip if the model existed before this run. Migrations
    # are append-only — schema changes get a separate migration:
    #   pnpm exec spree generate migration AddFooToBar foo:string
    def create_migration_file
      if @model_existed_before_run
        say_status :skip, 'migration (model already exists; add a new migration for schema changes)', :yellow
        return
      end
      super
    end

    # --- API surface ---

    def create_store_controller
      return unless options[:store]

      template 'store_controller.rb.tt', store_controller_path
    end

    def create_admin_controller
      return unless options[:admin]

      template 'admin_controller.rb.tt', admin_controller_path
    end

    def create_store_serializer
      return unless options[:store]

      template 'store_serializer.rb.tt', store_serializer_path

      # --store-name aliases the store-facing class under a different name
      # (e.g. Brand → Discount) while keeping the model/table internal.
      if store_external_name != bare_class_name
        template 'store_aliased_serializer.rb.tt',
                 "app/serializers/spree/api/v3/#{store_external_name.underscore}_serializer.rb"
      end
    end

    def create_admin_serializer
      return unless options[:admin]

      template 'admin_serializer.rb.tt', admin_serializer_path
    end

    def create_controller_specs
      return if options[:skip_specs]

      if options[:store]
        template 'store_controller_spec.rb.tt',
                 "spec/controllers/spree/api/v3/store/#{plural_name}_controller_spec.rb"
      end
      if options[:admin]
        template 'admin_controller_spec.rb.tt',
                 "spec/controllers/spree/api/v3/admin/#{plural_name}_controller_spec.rb"
        # Documents the endpoints in openapi/admin.yaml (`spree task
        # openapi:generate`): the SDK request types and the agent tools come
        # from there.
        template 'admin_integration_spec.rb.tt', "spec/integration/admin/#{plural_name}_spec.rb"
      end
    end

    def inject_routes
      return if options[:skip_routes]

      routes_file = api_routes_path

      # An installed gem is read-only, which is the normal case: a host app
      # declares its own routes instead, through the engine's route hook.
      unless File.exist?(routes_file) && File.writable?(routes_file)
        draw_app_routes
        return
      end

      inject_route_for(:store, store_route_line) if options[:store]
      inject_route_for(:admin, admin_route_line) if options[:admin]
    end

    # The Admin controller declares `scoped_resource :<plural>`; without a
    # matching catalog scope its keys cannot be granted to a staff role or
    # minted on a secret API key, so only full-access principals get in.
    def register_permission_scope
      return unless options[:admin]

      if File.exist?(File.join(destination_root, INITIALIZER_PATH))
        if File.read(File.join(destination_root, INITIALIZER_PATH)).include?("register_scope(:#{plural_name},")
          say_status :identical, "#{INITIALIZER_PATH} (#{plural_name} permission scope)", :blue
        else
          append_to_file INITIALIZER_PATH, permission_scope_block
        end
      else
        create_file INITIALIZER_PATH, permission_scope_block.lstrip
      end
    end

    def create_permission_locale
      return unless options[:admin]

      path = "config/locales/spree_#{plural_name}.en.yml"
      if File.exist?(File.join(destination_root, path))
        say_status :skip, "#{path} (owned-once; already exists)", :yellow
        return
      end

      template 'permissions.en.yml.tt', path
    end

    no_tasks do
    # A host app declares its API routes in config/routes.rb, inside the
    # engine's route hook that spree-starter ships ready to fill in. The
    # block must be registered before the engine draws its routes, which is
    # why it lives in routes.rb rather than an initializer.
    def draw_app_routes
      path = 'config/routes.rb'
      full = File.join(destination_root, path)

      unless File.exist?(full)
        say_status :skip, "#{path} not found — add the routes by hand", :yellow
        return
      end

      unless File.read(full).include?('Spree::Core::Engine.add_routes')
        say_status :skip, "#{path} has no `Spree::Core::Engine.add_routes` block — add the routes by hand", :yellow
        return
      end

      append_app_route(path, :store, store_route_line.strip) if options[:store]
      append_app_route(path, :admin, admin_route_line.strip) if options[:admin]
    end

    # Inserts one `resources` line into the named namespace. Idempotent: a
    # resource already declared there is left alone, so re-runs are safe.
    def append_app_route(path, namespace, route_line)
      full = File.join(destination_root, path)
      content = File.read(full)

      # Confined to the engine's route hook: an application may well have its
      # own `namespace :admin` earlier in the file, and a route inserted there
      # would never be drawn on the engine.
      hook = content[/^(\s*)Spree::Core::Engine\.add_routes do\n.*?^\1end\n/m]
      unless hook
        say_status :skip, "#{path} (no `Spree::Core::Engine.add_routes` block — add `#{route_line}` by hand)", :yellow
        return
      end

      match = hook.match(/^(\s*)namespace :#{namespace} do\n/)
      unless match
        say_status :skip, "#{path} (no :#{namespace} namespace — add `#{route_line}` by hand)", :yellow
        return
      end

      block = hook[match.end(0)..].to_s[/\A.*?^#{match[1]}end$/m].to_s
      if block.include?(route_line)
        say_status :identical, "#{path} (#{namespace}: #{route_line})", :blue
        return
      end

      updated_hook = hook.sub(match[0], "#{match[0]}#{match[1]}  #{route_line}\n")
      File.write(full, content.sub(hook, updated_hook))
      say_status :route, "#{path} (#{namespace}: #{route_line})", :green
    end
    end

    def print_summary
      say ''
      say "✓ Generated Spree::#{bare_class_name} API resource", :green
      say ''
      say "  Prefixed ID:  #{id_prefix}_xxxxxxxxxx"
      if store_external_name != bare_class_name
        say "  Store API:    /api/v3/store/#{store_external_plural}  (aliased from #{bare_class_name})"
      elsif options[:store]
        say "  Store API:    /api/v3/store/#{plural_name}  (#{writable? ? 'full CRUD' : 'read-only'})"
      end
      say "  Admin API:    /api/v3/admin/#{plural_name}  (full CRUD)" if options[:admin]
      say ''
      say '  Next steps:', :yellow
      say '    1. Review the generated model — add validations, scopes, callbacks'
      say '    2. Apply the migration:  pnpm exec spree migrate'
      if options[:admin]
        say "    3. Grant read_#{plural_name} / write_#{plural_name} to staff roles or secret API keys"
      else
        say '    3. Add an Admin API resource later to manage it from the dashboard'
      end
      say "    4. Add `has_many :#{plural_name}` to Spree::Store" if store_scoped?
      if options[:store] || options[:admin]
        say "    #{store_scoped? ? 5 : 4}. Run the specs:  pnpm exec spree test spec/controllers/spree/api/v3/"
      end
      if options[:admin] && !options[:skip_specs]
        say "    #{store_scoped? ? 6 : 5}. Document the Admin API (agent tools, SDK types):  pnpm exec spree task openapi:generate"
      end
      say ''
    end

    # --- Helpers exposed to templates and other actions ---

    no_tasks do
      def writable?
        options[:writable]
      end

      # A re-run reports the prefix the existing model declares, which an
      # earlier --id-prefix may have set.
      def id_prefix
        return super unless @model_existed_before_run

        File.read(File.join(destination_root, model_file_destination))[/^\s*has_prefix_id[\s(]+[:'"]?(\w+)/, 1] || super
      end

      # NamedBase's class_name includes the namespace prefix (e.g. Spree::Brand
      # when class_path is forced to ["spree"]). Templates that nest under
      # `module Spree` need the bare name to avoid Spree::Spree::Brand.
      def bare_class_name
        class_name.demodulize
      end

      # The external name the Store API surfaces this as. Defaults to the
      # canonical class name; --store-name overrides (e.g. Brand → Discount).
      def store_external_name
        options[:store_name] || bare_class_name
      end

      def store_external_plural
        store_external_name.tableize
      end

      # Used in templates that refer to the resource by singular/plural
      # snake_case identifiers (file names, route names).
      def singular_name
        file_name
      end

      def plural_name
        file_name.pluralize
      end

      def permission_group
        group = options[:permission_group].to_s
        raise Thor::Error, "--permission-group must be a lowercase identifier (got #{group.inspect})" unless group.match?(/\A[a-z][a-z0-9_]*\z/)

        group
      end

      # Attributes the controller permits on write. By default, every column
      # except references (FKs come through nested), attachments, rich text.
      def permitted_attribute_names
        writable_attributes.map(&:name)
      end

      # @return [Array<Array(String, Symbol, Boolean)>] each writable attribute,
      #   its `request_params` type, and whether creating needs it — the model
      #   template validates the presence of every one but booleans
      def request_param_attributes
        writable_attributes.map { |a| [a.name, REQUEST_PARAM_TYPES.fetch(a.type, :string), a.type != :boolean] }
      end

      # The arguments the generated specs pass to `create!`, one per line. A
      # reference to one of Spree's own models takes a record from Spree's
      # fixtures; any other is left for the developer to fill in.
      #
      # @return [Array<String>]
      def spec_record_arguments
        references = attributes.select(&:reference?).reject { |a| a.name == 'store' }
        known, unknown = references.partition { |a| spec_fixture_for(a) }
        arguments = [
          ('store: store' if store_scoped?),
          *known.map { |a| "#{a.name}: #{spec_fixture_for(a)}" },
          *spec_params(1),
          *attributes.select(&:password_digest?).map { "password: 'secret123'" }
        ].compact

        [
          *unknown.map { |a| "# Add `#{a.name}:` with a saved record#{" of #{spec_model_name(a)}" unless a.polymorphic?}." },
          *arguments[0...-1].map { |argument| "#{argument}," },
          *arguments.last(1)
        ]
      end

      # The writable attributes with a value each, as a request sends them. Specs
      # number the record they start with 1 and what they send 2, so a unique
      # attribute never clashes.
      #
      # @return [Array<String>]
      def spec_params(number)
        writable_attributes.map { |a| "#{a.name}: #{spec_value(a, number)}" }
      end

      # What shows that an update was saved: a text attribute reads back as sent.
      def spec_text_attribute
        writable_attributes.find { |a| a.type.in?(%i[string text]) }
      end

      # @return [String, nil] the call that loads the fixtures the references
      #   need: the catalog where that is enough, every record otherwise
      def spec_fixtures_call
        labels = attributes.select(&:reference?).filter_map { |a| spec_fixture_for(a) }
        return if labels.empty?

        labels.all? { |label| CATALOG_FIXTURES.value?(label) } ? 'use_record_fixtures :catalog' : 'use_record_fixtures'
      end

      def writable_attributes
        attributes.reject { |a| a.reference? || a.attachment? || a.attachments? || a.rich_text? || a.token? || a.password_digest? }
      end
    end

    private

    INITIALIZER_PATH = 'config/initializers/spree.rb'.freeze

    # A migration column type → the `request_params` type that documents it.
    REQUEST_PARAM_TYPES = {
      string: :string, text: :string, citext: :string,
      integer: :integer, bigint: :integer, float: :number, decimal: :decimal,
      boolean: :boolean, date: :date, datetime: :datetime, timestamp: :datetime,
      json: :hash, jsonb: :hash
    }.freeze

    def permission_scope_block
      <<~RUBY

        # Permissions for the #{bare_class_name} API — grants read_#{plural_name} / write_#{plural_name}
        # to staff roles and secret API keys. Labels: config/locales/spree_#{plural_name}.en.yml
        Spree.permissions.register_scope(:#{plural_name}, group: :#{permission_group}, resources: -> { [Spree::#{bare_class_name}] })
      RUBY
    end

    def spec_fixture_for(attribute)
      model_name = spec_model_name(attribute)
      CATALOG_FIXTURES[model_name] || ORDER_FIXTURES[model_name]
    end

    def spec_model_name(attribute)
      return if attribute.polymorphic?

      class_name = belongs_to_class_name_expr(attribute)
      return Spree.customer_class.to_s if class_name.include?('Spree.customer_class')
      return Spree.admin_user_class.to_s if class_name.include?('Spree.admin_user_class')

      class_name.delete(%q('"))
    end

    # Decimals travel as strings (`'1.00'`), never JSON numbers; a money
    # attribute sent as a number is refused.
    def spec_value(attribute, number)
      case attribute.type
      when :boolean then 'true'
      when :integer, :bigint then number.to_s
      when :float then "#{number}.5"
      when :decimal then "'#{number}.00'"
      when :date then "'2026-01-0#{number}'"
      when :datetime, :timestamp then "'2026-01-0#{number}T12:00:00Z'"
      when :json, :jsonb then "{ key: 'value #{number}' }"
      else "'#{attribute.name.humanize} #{number}'"
      end
    end

    # Where the model file lands. We use parent's class_path + file_name so
    # this stays in sync with whatever Spree::ModelGenerator decides.
    def model_file_destination
      File.join('app/models', class_path, "#{file_name}.rb")
    end

    def store_controller_path
      "app/controllers/spree/api/v3/store/#{plural_name}_controller.rb"
    end

    def admin_controller_path
      "app/controllers/spree/api/v3/admin/#{plural_name}_controller.rb"
    end

    def store_serializer_path
      "app/serializers/spree/api/v3/#{singular_name}_serializer.rb"
    end

    def admin_serializer_path
      "app/serializers/spree/api/v3/admin/#{singular_name}_serializer.rb"
    end

    # Absolute path to spree_api's routes.rb. On edge installs (SPREE_PATH set)
    # this resolves to the monorepo source; on a published-gem install it
    # resolves to the gem cache directory (typically read-only).
    def api_routes_path
      File.join(Gem.loaded_specs['spree_api'].full_gem_path, 'config/routes.rb')
    end

    # The routes line we inject into the Store namespace.
    # --writable expands to full CRUD; default is read-only (index/show).
    def store_route_line
      if store_external_name != bare_class_name
        # --store-name Discount: alias under a different external name,
        # but route to the canonical controller (brands).
        if writable?
          "        resources :#{store_external_plural}, controller: '#{plural_name}'"
        else
          "        resources :#{store_external_plural}, controller: '#{plural_name}', only: [:index, :show]"
        end
      elsif writable?
        "        resources :#{plural_name}"
      else
        "        resources :#{plural_name}, only: [:index, :show]"
      end
    end

    # Admin always gets full CRUD.
    def admin_route_line
      "        resources :#{plural_name}"
    end

    # The 8-space-indented sentinel markers.
    BEGIN_MARKER = '        # BEGIN spree:api_resource managed routes'.freeze
    END_MARKER   = '        # END spree:api_resource managed routes'.freeze

    # Idempotent injection. First run: insert sentinels + the route line at
    # the top of the namespace. Subsequent runs: find the existing sentinels
    # and insert the route line between them only if not already present.
    def inject_route_for(namespace, route_line)
      file = api_routes_path
      content = File.read(file)

      sentinel_pattern = sentinel_pattern_for(namespace)

      if content =~ sentinel_pattern
        # Sentinels exist for this namespace — find the block, check if
        # `resources :<plural>` is already there.
        block = Regexp.last_match(0)
        if block.include?(route_line.strip)
          say_status :identical, "routes.rb (#{namespace}: #{route_line.strip})", :blue
          return
        end

        # Insert just above the END marker, preserving the existing block.
        new_block = block.sub(END_MARKER, "#{route_line}\n#{END_MARKER}")
        File.write(file, content.sub(block, new_block))
        say_status :inject, "routes.rb (#{namespace}: #{route_line.strip})", :green
      else
        # First run for this namespace — inject the full block right after
        # the namespace's opening line.
        opening = "      namespace :#{namespace} do\n"
        new_block = "#{BEGIN_MARKER}\n#{route_line}\n#{END_MARKER}\n\n"
        updated = content.sub(opening, opening + new_block)
        if updated == content
          # The namespace anchor wasn't found — likely a non-default
          # routes.rb. Warn rather than silently claim success.
          say_status :skip, "routes.rb (#{namespace}: namespace block not found — add manually)", :yellow
          return
        end
        File.write(file, updated)
        say_status :inject, "routes.rb (#{namespace}: sentinels + #{route_line.strip})", :green
      end
    end

    # Match the BEGIN…END block scoped to a specific namespace. Anchors on
    # the namespace's opening line so we don't accidentally match the Admin
    # block when looking at Store and vice versa.
    def sentinel_pattern_for(namespace)
      /#{Regexp.escape("namespace :#{namespace} do")}.*?#{Regexp.escape(BEGIN_MARKER)}.*?#{Regexp.escape(END_MARKER)}/m
    end
  end
end
