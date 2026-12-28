module TypescriptModels
  # What Rails knows about the tables `@spree/server/db` covers: columns, value
  # lists, id prefixes, indexes and associations. The package's tests compare its
  # Drizzle models with this file, so a migration or an association changed in Ruby
  # fails until the TypeScript model follows.
  class Schema
    PATH = 'packages/server/schemas/rails.json'.freeze

    # A model is added here together with its Drizzle model.
    MODELS = %w[
      Spree::Address
      Spree::Cart
      Spree::Customer
      Spree::LineItem
      Spree::Media
      Spree::Order
      Spree::Product
      Spree::Product::Translation
      Spree::Variant
      Spree::VariantMedia
    ].freeze

    # Value lists Rails keeps in a constant instead of a validation.
    CONSTANT_VALUES = {
      'spree_orders.status' => -> { Spree::Order::STATUSES }
    }.freeze

    # MySQL has no jsonb, and Rails reports a bigint key as an integer.
    COLUMN_TYPES = { jsonb: :json }.freeze

    def self.models
      MODELS.map(&:constantize)
    end

    # @return [String] the file's contents
    def render
      "#{JSON.pretty_generate(data)}\n"
    end

    # @return [Hash] facts by table name
    def data
      models.sort_by(&:table_name).to_h { |model| [model.table_name, table(model)] }
    end

    private

    def models
      self.class.models
    end

    def table(model)
      {
        model: Spree::Base.polymorphic_api_type(model.name),
        id_prefix: model.try(:_prefix_id_prefix),
        columns: columns(model),
        indexes: indexes(model),
        associations: associations(model)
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
      return { stores_class_name: true } if reflections.any? { |reflection| reflection.polymorphic? && reflection.foreign_type == column }

      reflection = reflections.find { |candidate| candidate.foreign_key.to_s == column }
      return {} unless reflection
      return { polymorphic: true } if reflection.polymorphic?

      { references: reflection.klass.try(:_prefix_id_prefix) }
    end

    def values(model, column)
      constant = CONSTANT_VALUES["#{model.table_name}.#{column}"]
      return constant.call if constant
      return model.statuses if column == 'status' && model.respond_to?(:statuses)

      list = model.validators_on(column).grep(ActiveModel::Validations::InclusionValidator).first&.options&.fetch(:in, nil)
      list if list.is_a?(Array) && list.all?(String)
    end

    def indexes(model)
      model.connection.indexes(model.table_name).
        map { |index| { columns: Array(index.columns), unique: index.unique } }.
        sort_by { |index| index[:columns].join(',') }
    end

    def associations(model)
      reflections = model.reflect_on_all_associations.reject { |reflection| reflection.options[:deprecated] }
      reflections.filter_map { |reflection| association(model, reflection) }.sort_by { |association| association[:name] }
    end

    def association(model, reflection)
      return { name: reflection.name, polymorphic: true, targets: polymorphic_targets(model, reflection) } if reflection.polymorphic?
      return unless models.include?(reflection.klass)

      {
        name: reflection.name,
        target: reflection.klass.table_name,
        kind: reflection.macro,
        through: reflection.options[:through],
        foreign_key: (reflection.foreign_key unless reflection.options[:through]),
        conditions: conditions(model, reflection)
      }.compact
    end

    # The covered models that declare the other side (`as: :viewable`).
    def polymorphic_targets(model, reflection)
      models.select do |target|
        target.reflect_on_all_associations.any? { |other| other.options[:as] == reflection.name && other.klass == model }
      end.map(&:table_name).sort
    end

    # The rows an association leaves out, beyond its foreign key: `deleted_at` is
    # null, `completed_at` is not null, `owner_type` equals `customer`. One entry
    # is a string when it is anything more than that.
    def conditions(model, reflection)
      record = model.new
      record[model.primary_key] = 1
      foreign_key = reflection.foreign_key.to_s

      predicates = record.association(reflection.name).scope.where_clause.send(:predicates)
      # Rails adds this to a `:through` association of an unsaved record.
      predicates = predicates.reject { |predicate| predicate == '1=0' }
      predicates.filter_map { |predicate| condition(reflection, foreign_key, predicate) }.uniq
    end

    def condition(reflection, foreign_key, predicate)
      return predicate.to_s unless predicate.respond_to?(:left) && predicate.left.respond_to?(:name)

      column = predicate.left.name.to_s
      return if predicate.left.relation.name != reflection.klass.table_name
      return if [foreign_key, reflection.active_record_primary_key.to_s].include?(column)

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
