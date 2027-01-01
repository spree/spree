module TypescriptModels
  # What Rails knows about the tables `@spree/server/db` covers: columns, value
  # lists, id prefixes, indexes, foreign keys and associations. The package's tests compare its
  # Drizzle models with this file, so a migration or an association changed in Ruby
  # fails until the TypeScript model follows.
  class Schema
    PATH = 'packages/server/schemas/rails.json'.freeze

    LEGACY = 'read only by an upgrade task; dropped in Spree 6.3'.freeze
    SIGN_IN = 'credentials and sign-in sessions'.freeze
    BOOKKEEPING = 'internal bookkeeping no handler needs'.freeze

    # Every other model of core has a Drizzle model.
    NOT_COVERED = {
      'Spree::InvoiceSequence' => BOOKKEEPING,
      'Spree::MaintenanceTaskRun' => BOOKKEEPING,
      'Spree::NumberSequence' => BOOKKEEPING,
      'Spree::UpgradeRecord' => BOOKKEEPING,
      'Spree::OauthAccessGrant' => SIGN_IN,
      'Spree::OauthAccessToken' => SIGN_IN,
      'Spree::OauthApplication' => SIGN_IN,
      'Spree::RefreshToken' => SIGN_IN,
      'Spree::UserIdentity' => SIGN_IN,
      'Spree::StoreCreditCategory' => LEGACY,
      'Spree::StoreCreditType' => LEGACY,
      'Spree::StorePaymentMethod' => LEGACY,
      'Spree::StoreProduct' => LEGACY,
      'Spree::StorePromotion' => LEGACY,
      'Spree::TaxonRule' => LEGACY,
      'Spree::Taxonomy' => LEGACY,
      'Spree::Zone' => LEGACY,
      'Spree::ZoneMember' => LEGACY
    }.freeze

    # Columns that store the class of a provider, by the registry it comes from.
    PROVIDER_COLUMNS = {
      'spree_delivery_methods.fulfillment_provider' => :fulfillment_providers,
      'spree_delivery_methods.pickup_point_provider' => :pickup_point_providers,
      'spree_delivery_methods.rate_provider' => :delivery_rate_providers,
      'spree_digital_assets.provider_type' => :digital_asset_providers,
      'spree_markets.tax_provider' => :tax_providers,
      'spree_seller_payouts.provider' => :payout_providers,
      'spree_seller_transfers.provider' => :payout_providers
    }.freeze

    # What Spree stores in an association no other model declares its side of (`as: :item`).
    POLYMORPHIC_TARGETS = {
      'spree_api_keys.created_by' => %w[Spree::AdminUser Spree::ApiKey],
      'spree_api_keys.revoked_by' => %w[Spree::AdminUser Spree::ApiKey],
      'spree_consent_records.owner' => %w[Spree::Order],
      'spree_import_rows.item' => %w[Spree::Customer Spree::Product Spree::PurchaseOrder Spree::Variant],
      'spree_order_documents.uploaded_by' => %w[Spree::AdminUser Spree::ApiKey Spree::Customer],
      'spree_payment_setup_sessions.payment_source' => %w[Spree::CreditCard Spree::PaymentSource],
      'spree_payments.source' => %w[Spree::PaymentSource],
      'spree_store_credit_events.originator' => %w[Spree::GiftCard Spree::Refund]
    }.freeze

    # Settings that hold a record's id, or a class by the family it belongs to. Their
    # declarations say only that they are strings.
    PREFERENCE_IDS = {
      'Spree::CollectionRules::CustomField' => { custom_field_definition_id: 'Spree::CustomFieldDefinition' },
      'Spree::Imports::PriceListPrices' => { price_list_id: 'Spree::PriceList' }
    }.freeze
    PREFERENCE_CLASSES = {
      'Spree::Channel' => { order_routing_strategy: 'Spree::OrderRouting::Strategy::Base' },
      'Spree::Store' => { order_routing_strategy: 'Spree::OrderRouting::Strategy::Base', payout_provider: 'Spree::PayoutProvider::Base' }
    }.freeze

    # On an expression in PostgreSQL, `lower(email)`, and on the column in SQLite.
    EXPRESSION_INDEXES = { 'spree_consent_records' => [%w[email]] }.freeze

    # SQLite has no jsonb.
    COLUMN_TYPES = { jsonb: :json }.freeze

    # Other specs define models of their own, which stay loaded.
    #
    # @param models [Array<Class>]
    # @return [Array<Class>] those that core defines
    def self.from_core(models)
      app = Spree::Core::Engine.root.join('app').to_s
      models.select { |model| model.name&.safe_constantize == model && Object.const_source_location(model.name)&.first.to_s.start_with?(app) }
    end

    delegate :from_core, to: :class

    # @return [String] the file's contents
    def render
      "#{JSON.pretty_generate({ id_prefixes: id_prefixes, **data })}\n"
    end

    # @return [Hash] facts by table name
    def data
      @data ||= models.sort_by(&:table_name).to_h { |model| [model.table_name, table(model)] }
    end

    # @return [Array<Class>] the covered models
    def models
      @models ||= begin
        # A model that is not loaded yet would be missing from the polymorphic targets.
        Rails.application.eager_load!
        models = from_core(ActiveRecord::Base.descendants).select { |model| !model.abstract_class? && model.base_class? && NOT_COVERED.exclude?(model.name) }
        models + models.filter_map { |model| model.const_get(:Translation, false) if model.const_defined?(:Translation, false) }
      end
    end

    # @return [Array<Class>] the classes of core a column can name
    def types(model, column)
      return Spree::CustomField::TYPE_TOKENS.values.map(&:constantize) if column == 'field_type'
      return from_core(model.descendants) if column == model.inheritance_column

      registry = PROVIDER_COLUMNS["#{model.table_name}.#{column}"]
      registry ? from_core(Spree.public_send(registry).map { |type| type.to_s.constantize }) : []
    end

    # What a calculator belongs to.
    def calculator_owner(type)
      type.name.include?('Shipping') ? :delivery_method : :promotion_action
    end

    private

    # The prefix of every model in core, covered or not, by API type name. A
    # subclass that shares its parent's table shares its prefix too.
    def id_prefixes
      models # loads every model
      from_core(Spree::Base.descendants).
        select { |model| model.base_class? && model._prefix_id_prefix }.
        to_h { |model| [Spree::Base.polymorphic_api_type(model.name), model._prefix_id_prefix] }.sort.to_h
    end

    def table(model)
      {
        model: Spree::Base.polymorphic_api_type(model.name),
        id_prefix: model.try(:_prefix_id_prefix),
        columns: columns(model),
        indexes: indexes(model),
        foreign_keys: foreign_keys(model),
        associations: associations(model),
        preferences: preferences(model),
        **files(model)
      }.reject { |key, value| key == :preferences && value.nil? }
    end

    # The JSON Schema of each setting. A model with subclasses has them by the
    # subclass's short name, and calculators by what they calculate for first, as
    # promotions and delivery methods each have a `flat_rate`.
    def preferences(model)
      return if model.connection.columns(model.table_name).none? { |column| column.name == 'preferences' }

      subclasses = from_core(model.descendants).sort_by(&:name)
      return settings(model).presence if subclasses.empty?
      return subclasses.to_h { |type| [type.api_type, settings(type)] }.sort.to_h unless model == Spree::Calculator

      subclasses.group_by { |type| calculator_owner(type) }.
        transform_values { |types| types.to_h { |type| [type.api_type, settings(type)] }.sort.to_h }
    end

    # A secret an older row may still hold is named, so that no reader returns it.
    def settings(model)
      schemas = model.preference_json_schema['properties'].transform_values { |schema| schema.except('x-spree-widget', 'x-spree-choice-labels') }
      model.secret_preference_names.each { |name| schemas[name.to_s] = { 'x-spree-secret' => true } }
      PREFERENCE_IDS.fetch(model.name, {}).each do |name, target|
        schemas.fetch(name.to_s).merge!('format' => 'prefixed-id', 'x-spree-prefix' => target.constantize._prefix_id_prefix)
      end
      PREFERENCE_CLASSES.fetch(model.name, {}).each do |name, base|
        schema = schemas.fetch(name.to_s)
        schema['x-spree-class-family'] = base.constantize.api_typed_family
        schema['default'] = Spree::ApiTyped.api_type_for(schema['default']) if schema['default']
      end
      schemas
    end

    # Read from the database, since a model hides the columns it ignores.
    def columns(model)
      model.connection.columns(model.table_name).sort_by(&:name).map do |column|
        {
          name: column.name,
          type: type(column),
          null: column.null,
          default: default(model, column),
          **reference(model, column.name),
          enum: model.defined_enums[column.name],
          values: values(model, column.name)
        }.compact
      end
    end

    # As the database stores it, so a class or an enum has its class name or number.
    # A decimal is a string, as the PostgreSQL driver reads it.
    def default(model, column)
      value = model.connection.lookup_cast_type(column.sql_type).deserialize(column.default)
      value.is_a?(BigDecimal) ? value.to_s('F').delete_suffix('.0') : value
    end

    # A large number that is not a key, which JavaScript has to be told to read as one.
    # Keys are told apart by name: SQLite has them as integers, PostgreSQL as bigints.
    def type(column)
      return :bigint if column.sql_type == 'bigint' && !column.name.match?(/(\A|_)id\z/)

      COLUMN_TYPES.fetch(column.type, column.type)
    end

    def reference(model, column)
      reflections = model.reflect_on_all_associations(:belongs_to)
      return { stores_class_name: true, class_names: class_names(model, column) }.compact if stores_class_name?(model, column)

      reflection = reflections.find { |candidate| candidate.foreign_key.to_s == column }
      return {} unless reflection
      return { polymorphic: polymorphic_prefixes(model, reflection) } if reflection.polymorphic?

      { references: reflection.klass.try(:_prefix_id_prefix) }
    end

    def stores_class_name?(model, column)
      return true if column == model.inheritance_column || PROVIDER_COLUMNS.key?("#{model.table_name}.#{column}")

      model.respond_to?(:api_type_resolver) && model.api_type_resolver(column).present?
    end

    # The classes whose short name does not lead back to them by adding `Spree::`.
    def class_names(model, column)
      names = types(model, column).to_h { |type| [type.api_type, type.name] }
      names.reject { |api_type, name| name == "Spree::#{api_type.camelize}" }.sort.to_h.presence
    end

    # The types the association can point at, with the id prefix of each.
    def polymorphic_prefixes(model, reflection)
      targets(model, reflection).to_h { |target| [Spree::Base.polymorphic_api_type(target.polymorphic_name), target._prefix_id_prefix] }.sort.to_h
    end

    # The models that declare the other side (`as: :viewable`), the actors, and the
    # ones listed above. A subclass is stored as its base class.
    def targets(model, reflection)
      @targets ||= {}
      @targets[[model, reflection.name]] ||= begin
        listed = POLYMORPHIC_TARGETS.fetch("#{model.table_name}.#{reflection.name}", [])
        listed += Spree.actor_classes if model.try(:acted_by_associations)&.include?(reflection.name)
        declared = from_core(Spree::Base.descendants).select do |target|
          target.reflect_on_all_associations.any? { |other| other.options[:as] == reflection.name && other.klass == model }
        end
        (declared.map(&:base_class) + listed.map(&:constantize)).uniq
      end
    end

    def values(model, column)
      return if stores_class_name?(model, column)
      return model.statuses if column == 'status' && model.respond_to?(:statuses)

      list = model.validators_on(column).grep(ActiveModel::Validations::InclusionValidator).first&.options&.fetch(:in, nil)
      list if list.is_a?(Array) && list.all?(String)
    end

    def indexes(model)
      model.connection.indexes(model.table_name).
        # The columns of one on an expression, such as `lower(name)`, are not a list.
        select { |index| index.columns.is_a?(Array) && EXPRESSION_INDEXES.fetch(model.table_name, []).exclude?(index.columns) }.
        map { |index| { columns: index.columns, unique: index.unique, where: plain_condition(index.where) }.compact }.
        sort_by { |index| [index[:columns].join(','), index[:unique].to_s] }
    end

    # Each database writes the condition of an index in its own way: PostgreSQL has
    # `((status)::text = 'open'::text)` for `status = 'open'`, and an array for `IN`.
    # Its types are lowercase, unlike the class names in a string.
    def plain_condition(sql)
      return if sql.nil?

      condition = sql.gsub(/::(character varying|[a-z]+)(\[\])?|[()"]/, '').gsub(/= ANY ARRAY\[(.*?)\]/, 'IN \1')
      raise "Compare the condition `#{sql}` by hand: without its parentheses it is ambiguous" if condition.match?(/ or /i)

      condition.gsub(/'[^']*'|[^']+/) { |part| part.start_with?("'") ? part : part.downcase }
    end

    # The constraints the database enforces, not every column that holds an id.
    def foreign_keys(model)
      model.connection.foreign_keys(model.table_name).sort_by { |key| Array(key.column).join(',') }.map do |key|
        {
          columns: Array(key.column),
          references: { table: key.to_table, columns: Array(key.primary_key) },
          on_delete: key.on_delete,
          on_update: key.on_update
        }.compact
      end
    end

    # With the ones a subclass adds, such as the products of a promotion rule.
    def associations(model)
      declared = [model, *from_core(model.descendants).sort_by(&:name)].flat_map do |klass|
        klass.reflect_on_all_associations.map { |reflection| [klass, reflection] }
      end
      declared = declared.reject { |_, reflection| reflection.options[:deprecated] }.uniq { |_, reflection| reflection.name }
      declared.filter_map { |klass, reflection| association(klass, reflection) }.sort_by { |association| association[:name] }
    end

    # Whether a slot is on private storage is known only for a private document: for
    # the others Rails keeps the service's name, and the two may be the same.
    def files(model)
      slots = model.try(:reflect_on_all_attachments).to_a.map { |attachment| attachment.name.to_s }.sort
      return {} if slots.empty?

      { files: slots.index_with { |slot| { private_document: model.private_document_limits.key?(slot.to_sym) } } }
    end

    def association(model, reflection)
      if reflection.polymorphic?
        return { name: reflection.name, polymorphic: true,
                 targets: (targets(model.base_class, reflection) & models).map(&:table_name).sort }
      end
      return if models.exclude?(reflection.klass.base_class) || chained?(reflection)

      {
        name: reflection.name,
        declared_by: (model.name unless model.base_class?),
        target: reflection.klass.table_name,
        kind: reflection.macro,
        through: reflection.options[:through],
        foreign_key: (reflection.foreign_key unless reflection.options[:through]),
        primary_key: primary_key(reflection),
        conditions: conditions(model, reflection)
      }.compact
    end

    # The column the foreign key points at, when it is not the id.
    def primary_key(reflection)
      return if reflection.options[:through]

      key = reflection.belongs_to? ? reflection.association_primary_key : reflection.active_record_primary_key
      key unless key == 'id'
    end

    # Through a table with records of its own, not a plain join table. Drizzle cannot
    # leave out deleted rows of the table in between, so there is no such relation.
    def chained?(reflection)
      reflection.options[:through] && reflection.through_reflection.klass.try(:_prefix_id_prefix)
    end

    # The rows an association leaves out, beyond its foreign key: `deleted_at` is
    # null, `completed_at` is not null, `owner_type` equals `customer`. One entry
    # is a string when it is anything more than that.
    def conditions(model, reflection)
      record = model.new
      record[model.primary_key] = 1

      predicates = record.association(reflection.name).scope.where_clause.send(:predicates)
      # Rails adds this to a `:through` association of an unsaved record.
      predicates = predicates.reject { |predicate| predicate == '1=0' }
      predicates.filter_map { |predicate| condition(reflection, predicate) }.uniq
    end

    def condition(reflection, predicate)
      return predicate if predicate.is_a?(String)
      return predicate.class.name.demodulize unless predicate.respond_to?(:left) && predicate.left.respond_to?(:name)

      column = predicate.left.name.to_s
      if predicate.left.relation.name != reflection.klass.table_name
        # The key that joins the table in between, or a condition on another table.
        return if reflection.through_reflection&.foreign_key.to_s == column

        return "#{predicate.left.relation.name}.#{column}"
      end
      return if [reflection.foreign_key, reflection.active_record_primary_key].flatten.map(&:to_s).include?(column)

      value = predicate.right
      value = value.value_for_database if value.respond_to?(:value_for_database)
      case predicate
      when Arel::Nodes::Equality then { column: column, equals: column == 'type' || column.end_with?('_type') ? Spree::Base.polymorphic_api_type(value) : value }
      when Arel::Nodes::NotEqual then { column: column, not: value }
      else "#{column}: #{predicate.class.name.demodulize}"
      end
    end
  end
end
