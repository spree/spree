require_relative 'schema'

module TypescriptModels
  # A row for every model that has no record yet, with a value in each column and
  # with its keys pointing at these rows and at the records there are. A model that
  # can belong to several kinds of record, or has subclasses, gets a row for each,
  # and one with `deleted_at` a deleted copy.
  #
  # Written as rows, without validations: the tests compare what is stored.
  class LinkedRows
    # Sampled as text, they could not be read back.
    ENCODED = %w[secret_preferences].freeze
    # What a check constraint asks for, with an entry for each row.
    CONSTRAINED = {
      'spree_commission_lines' => [{ 'fulfillment_id' => nil }, { 'line_item_id' => nil }],
      'spree_discounts' => [{ 'amount' => BigDecimal('-1.25') }]
    }.freeze
    SAMPLES = {
      string: 'sample', text: 'sample', decimal: BigDecimal('1.25'), integer: 7, bigint: 8, boolean: true, date: Date.new(2026, 2, 3),
      datetime: Time.utc(2026, 2, 3, 4, 5, 6.789r), json: { 'nested' => { 'list' => [1, 'two'] } }
    }.freeze

    # @param schema [Schema]
    # @param records [Array<ActiveRecord::Base>] the records there are; a key points
    #   at the first one that its association accepts
    def initialize(schema, records)
      @schema = schema
      @facts = schema.data
      @by_table = records.group_by { |record| record.class.table_name }
    end

    # @return [Array<ActiveRecord::Base>] the inserted records
    attr_reader :records

    # Inserts the rows with the columns that must have a value. Call {#fill} once
    # every record exists.
    def insert
      @rows = @schema.models.reject { |model| @by_table.key?(model.table_name) }.flat_map do |model|
        insert_rows(model).tap { |rows| @by_table[model.table_name] = rows.pluck(:record) }
      end
      @records = @rows.pluck(:record)
    end

    def fill
      @rows.each do |row|
        record = row[:record]
        values = columns(record.class).to_h { |column| [column[:name], value(record.class, column, row[:position])] }
        values.merge!(constrained(record.class, row[:position]))
        values['deleted_at'] = Time.current if row[:deleted]
        # `update_all` also writes the columns a model marks as read-only.
        free_keys(values) { |free| record.class.unscoped.where(id: record.id).update_all(free) }
      end
    end

    # A value for a column a record leaves empty.
    #
    # @param position [Integer] which of the model's rows it is for
    def value(model, column, position = 0)
      model = model.base_class
      name = column[:name]
      # One default is enough, and the store comes with some.
      return model.where(name => true).none? if name == 'default'
      return class_name(model, name, position) if column[:stores_class_name]
      return settings(subclass(model, position)) if name == 'preferences'

      target = target(model, name, position)
      return target.id if target

      sample = column[:values]&.first || column[:enum]&.keys&.first || SAMPLES.fetch(column[:type])
      sample.is_a?(String) && !column[:values] && !column[:enum] && position.positive? ? "#{sample}-#{position}" : sample
    end

    # Every other setting a class declares, so its other ones read as their default.
    # A setting whose default Rails computes is always stored, as Rails does.
    def settings(model)
      names = model.preference_schema.pluck(:key)
      stored = names.values_at(*names.each_index.select(&:even?)) | names.select { |name| model.preference_definitions[name][:dynamic_default] }
      stored.to_h { |name| [name.to_s, setting(model, name)] }.compact.merge('added_by_an_app' => 'sample')
    end

    private

    def subclass(model, position)
      types = @schema.types(model, model.inheritance_column)
      types.any? ? types[position % types.size] : model
    end

    def setting(model, name)
      definition = model.preference_definitions[name]
      reference = Schema::PREFERENCE_IDS.dig(model.name, name)
      return first_id(reference.constantize) if reference

      base = Schema::PREFERENCE_CLASSES.dig(model.name, name)
      return base.sub('Base', 'Custom') if base

      choices = definition[:choices].respond_to?(:call) ? definition[:choices].call : definition[:choices]
      return choices.last if choices.is_a?(Array)

      case definition[:type]
      when :array then list_setting(definition)
      when :hash then { 'EUR' => '12.5', 'USD' => 7 }
      when :string, :text then { currency: 'EUR', iso_country: 'DE', locale: 'de' }.fetch(definition[:format], 'sample')
      when :date then '2026-02-03'
      else SAMPLES.fetch(definition[:type] == :money ? :decimal : definition[:type]).as_json
      end
    end

    def list_setting(definition)
      case definition[:of]
      when :id then [first_id(Spree::Preferences::Preferable.preference_model(definition))].compact
      when :object then [definition[:properties].transform_values { '1.25' }.stringify_keys]
      else definition[:format] == :iso_country ? %w[DE PL] : %w[one two]
      end
    end

    def first_id(model)
      @by_table.fetch(model.table_name, []).first&.id&.to_s
    end

    def columns(model)
      @facts.fetch(model.table_name)[:columns].reject { |column| ['id', 'deleted_at', *ENCODED].include?(column[:name]) }
    end

    def insert_rows(model)
      facts = @facts.fetch(model.table_name)
      kinds = facts[:associations].filter_map { |association| association[:targets]&.size }.max
      subclasses = @schema.types(model, model.inheritance_column).size
      count = [kinds.to_i, subclasses, CONSTRAINED.fetch(model.table_name, []).size, 1].max
      rows = Array.new(count) { |position| { record: insert_row(model, position), position: position } }
      return rows if facts[:columns].none? { |column| column[:name] == 'deleted_at' }

      rows << { record: insert_row(model, count), position: count, deleted: true }
    end

    # The keys follow in {#fill}, since the rows they point at may not exist yet.
    def insert_row(model, position)
      required = columns(model).reject do |column|
        column[:null] && column[:name] != model.inheritance_column && !CONSTRAINED.key?(model.table_name)
      end
      row = required.to_h do |column|
        key = column[:name].end_with?('_id') && column[:type] == :integer
        [column[:name], key ? target(model, column[:name], position)&.id || missing_id : value(model, column, position)]
      end
      row['default'] = false if row.key?('default')
      row.merge!(constrained(model, position))
      free_keys(row) { |values| model.unscoped.find(model.insert!(values, returning: :id).first['id']) }
    end

    def constrained(model, position)
      CONSTRAINED.fetch(model.table_name, [])[position] || {}
    end

    # A unique index may allow one row for a pair of records. A second one then has
    # a key that points at nothing.
    def free_keys(values)
      keys = values.keys.grep(/_id\z/)
      [nil, *keys].each do |key|
        changed = key ? values.merge(key => missing_id) : values
        return ActiveRecord::Base.transaction(requires_new: true) { yield changed }
      rescue ActiveRecord::RecordNotUnique
        raise if key == keys.last
      end
    end

    def missing_id
      @missing_id = (@missing_id || 1_000_000) + 1
    end

    # The record a key points at, if there is one yet.
    def target(model, name, position)
      association = association(model, name)
      table = association && (association[:target] || target_table(model, association, position))
      return unless table

      owner = association[:declared_by]&.constantize || model
      reflection = owner.reflect_on_association(association[:name])
      @by_table.fetch(table, []).find { |record| accepts?(reflection, record) }
    end

    # Each kind of calculator belongs to one kind of record, which its settings depend on.
    def target_table(model, association, position)
      targets = association[:targets]
      return targets[position % targets.size] unless model == Spree::Calculator

      @schema.calculator_owner(subclass(model, position)) == :delivery_method ? Spree::DeliveryMethod.table_name : Spree::PromotionAction.table_name
    end

    # The `belongs_to` a key is of.
    def association(model, name)
      @facts.fetch(model.table_name)[:associations].find do |association|
        next association[:foreign_key] == name if association[:kind] == :belongs_to

        association[:targets].present? && "#{association[:name]}_id" == name
      end
    end

    # A calculator belongs to a promotion action, but only to one that has a calculator.
    def accepts?(reflection, record)
      return record.is_a?(reflection.klass) unless reflection.polymorphic?

      inverse = reflection.options[:inverse_of]
      !inverse || record.class.reflect_on_association(inverse).present?
    end

    def class_name(model, name, position)
      types = @schema.types(model, name)
      return types[position % types.size].name if name == model.inheritance_column && types.any?
      return model.name if name == model.inheritance_column

      association = association(model, name.sub(/_type\z/, '_id'))
      return types.first&.name || 'Spree::Order' unless association

      table = target_table(model, association, position)
      @schema.models.find { |target| target.table_name == table }.polymorphic_name
    end
  end
end
