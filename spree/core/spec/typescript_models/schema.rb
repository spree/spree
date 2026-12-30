module TypescriptModels
  # What Rails knows about the tables `@spree/server/db` covers: columns, value
  # lists, id prefixes, indexes, foreign keys and associations. The package's tests compare its
  # Drizzle models with this file, so a migration or an association changed in Ruby
  # fails until the TypeScript model follows.
  class Schema
    PATH = 'packages/server/schemas/rails.json'.freeze

    # A model is added here together with its Drizzle model.
    MODELS = %w[
      Spree::Address
      Spree::Cart
      Spree::CustomField
      Spree::CustomField::Translation
      Spree::CustomFieldChoice
      Spree::CustomFieldChoice::Translation
      Spree::CustomFieldDefinition
      Spree::CustomFieldDefinition::Translation
      Spree::Customer
      Spree::ExternalReference
      Spree::LineItem
      Spree::Media
      Spree::Order
      Spree::Product
      Spree::Product::Translation
      Spree::Variant
      Spree::VariantMedia
    ].freeze

    # MySQL has no jsonb, and Rails reports a bigint key as an integer.
    COLUMN_TYPES = { jsonb: :json }.freeze

    # @return [String] the file's contents
    def render
      "#{JSON.pretty_generate({ id_prefixes: id_prefixes, **data })}\n"
    end

    # @return [Hash] facts by table name
    def data
      models.sort_by(&:table_name).to_h { |model| [model.table_name, table(model)] }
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

    def models
      @models ||= begin
        # A model that is not loaded yet would be missing from the polymorphic targets.
        Rails.application.eager_load!
        MODELS.map(&:constantize)
      end
    end

    def table(model)
      {
        model: Spree::Base.polymorphic_api_type(model.name),
        id_prefix: model.try(:_prefix_id_prefix),
        columns: columns(model),
        indexes: indexes(model),
        foreign_keys: foreign_keys(model),
        associations: associations(model),
        **files(model)
      }
    end

    # Read from the database, since a model hides the columns it ignores.
    def columns(model)
      model.connection.columns(model.table_name).sort_by(&:name).map do |column|
        {
          name: column.name,
          type: COLUMN_TYPES.fetch(column.type, column.type),
          null: column.null,
          **reference(model, column.name),
          values: values(model, column.name)
        }.compact
      end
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
      return true if column == model.inheritance_column

      model.respond_to?(:api_type_resolver) && model.api_type_resolver(column).present?
    end

    # The classes whose short name does not lead back to them by adding `Spree::`.
    def class_names(model, column)
      return unless [model.inheritance_column, 'field_type'].include?(column)

      names = column == 'field_type' ? Spree::CustomField::TYPE_TOKENS : from_core(model.descendants).to_h { |type| [type.api_type, type.name] }
      names.reject { |api_type, name| name == "Spree::#{api_type.camelize}" }.sort.to_h.presence
    end

    # Other specs define models of their own, which stay loaded.
    def from_core(models)
      models.select { |model| model.name&.safe_constantize == model && Object.const_source_location(model.name)&.first.to_s.start_with?(Spree::Core::Engine.root.join('app').to_s) }
    end

    # The types the association can point at, with the id prefix of each.
    def polymorphic_prefixes(model, reflection)
      targets = reverse_side(model, reflection, from_core(Spree::Base.descendants))
      targets |= Spree.actor_classes.map(&:constantize) if model.try(:acted_by_associations)&.include?(reflection.name)

      targets.to_h { |target| [Spree::Base.polymorphic_api_type(target.polymorphic_name), target._prefix_id_prefix] }.sort.to_h
    end

    def values(model, column)
      return model.statuses if column == 'status' && model.respond_to?(:statuses)

      list = model.validators_on(column).grep(ActiveModel::Validations::InclusionValidator).first&.options&.fetch(:in, nil)
      list if list.is_a?(Array) && list.all?(String)
    end

    def indexes(model)
      model.connection.indexes(model.table_name).
        map { |index| { columns: Array(index.columns), unique: index.unique, where: plain_condition(index.where) }.compact }.
        sort_by { |index| index[:columns].join(',') }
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

    def associations(model)
      reflections = model.reflect_on_all_associations.reject { |reflection| reflection.options[:deprecated] }
      reflections.filter_map { |reflection| association(model, reflection) }.sort_by { |association| association[:name] }
    end

    # Whether a slot is on private storage is known only for a private document: for
    # the others Rails keeps the service's name, and the two may be the same.
    def files(model)
      slots = model.try(:reflect_on_all_attachments).to_a.map { |attachment| attachment.name.to_s }.sort
      return {} if slots.empty?

      { files: slots.index_with { |slot| { private_document: model.private_document_limits.key?(slot.to_sym) } } }
    end

    def association(model, reflection)
      return { name: reflection.name, polymorphic: true, targets: polymorphic_targets(model, reflection) } if reflection.polymorphic?
      return if models.exclude?(reflection.klass) || chained?(reflection)

      {
        name: reflection.name,
        target: reflection.klass.table_name,
        kind: reflection.macro,
        through: reflection.options[:through],
        foreign_key: (reflection.foreign_key unless reflection.options[:through]),
        conditions: conditions(model, reflection)
      }.compact
    end

    # Through a table with records of its own, not a plain join table. Drizzle cannot
    # leave out deleted rows of the table in between, so there is no such relation.
    def chained?(reflection)
      reflection.options[:through] && reflection.through_reflection.klass.try(:_prefix_id_prefix)
    end

    # The covered models that declare the other side (`as: :viewable`).
    def polymorphic_targets(model, reflection)
      reverse_side(model, reflection, models).map(&:table_name).sort
    end

    def reverse_side(model, reflection, candidates)
      candidates.select do |target|
        target.reflect_on_all_associations.any? { |other| other.options[:as] == reflection.name && other.klass == model }
      end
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
      return predicate.to_s unless predicate.respond_to?(:left) && predicate.left.respond_to?(:name)

      column = predicate.left.name.to_s
      if predicate.left.relation.name != reflection.klass.table_name
        # The key that joins the table in between, or a condition on another table.
        return if reflection.through_reflection&.foreign_key.to_s == column

        return "#{predicate.left.relation.name}.#{column}"
      end
      return if [reflection.foreign_key, reflection.active_record_primary_key].map(&:to_s).include?(column)

      value = predicate.right
      value = value.value_for_database if value.respond_to?(:value_for_database)
      case predicate
      when Arel::Nodes::Equality then { column: column, equals: column.end_with?('_type') ? Spree::Base.polymorphic_api_type(value) : value }
      when Arel::Nodes::NotEqual then { column: column, not: value }
      else "#{column}: #{predicate.class.name.demodulize}"
      end
    end
  end
end
