# frozen_string_literal: true

module Spree
  class CustomFieldDefinition
    # The `validations` rules a definition places on its values. Which rules
    # apply is up to the field type (`supported_validation_rules`); every type
    # takes `required`, which the server leaves to the forms that edit the
    # value. Values are checked against the rules in Spree::CustomField, on
    # new writes only.
    #
    # A `choice` field's `choices` are read and written with the rules, but
    # each is a Spree::CustomFieldChoice row, so its label can be translated.
    module ValidationRules
      extend ActiveSupport::Concern

      BOUND_RULES = %w[min max].freeze
      BOOLEAN_RULES = %w[required multiple].freeze

      included do
        has_many :choices, -> { order(:position, :id) }, class_name: 'Spree::CustomFieldChoice',
                                                         inverse_of: :custom_field_definition, dependent: :destroy

        before_validation :normalize_validations
        validate :validations_must_apply_to_field_type
        validate :sortable_must_be_single_choice
        validate :multiple_must_stay_while_values_hold_several, on: :update
        after_update :unwrap_single_choice_lists, if: :multiple_choices_turned_off?
        after_save :store_written_choices
        # Not before: a save that fails or is rolled back keeps the list for the next attempt.
        after_commit -> { @written_choices = nil }
      end

      class_methods do
        # Moves choices that 6.1 development versions kept in `validations`
        # into rows. A definition that already has rows keeps them.
        #
        # @return [Integer] how many definitions were changed
        def move_choices_to_records
          choice_type = Spree::CustomField::TYPE_TOKENS['choice']

          where(field_type: choice_type).find_each.count { |definition| definition.send(:move_stored_choices_to_records) }
        end
      end

      # Accepts permitted request params as well as a plain hash. The rules
      # are replaced as a whole, `choices` included: choices the new rules
      # leave out are removed when the definition is saved.
      def validations=(rules)
        rules = rules.to_h if rules.respond_to?(:permitted?)
        if rules.is_a?(Hash)
          rules = rules.deep_stringify_keys
          @written_choices = rules.delete('choices') || []
        elsif rules.nil?
          @written_choices = []
        end
        super
      end

      # A reload discards a list of choices that was assigned and not saved.
      def reload(*)
        @written_choices = nil
        super
      end

      # @return [Hash{String => Object}] the rules as they are written, a choice
      #   field's `choices` included; empty when there are none
      def validation_rules
        rules = stored_validation_rules
        choice_list = written_or_stored_choices
        choice_list.any? ? rules.merge('choices' => choice_list) : rules
      end

      # The rules the column holds: every rule but `choices`, read without
      # loading them.
      #
      # @return [Hash{String => Object}]
      def stored_validation_rules
        rules = self[:validations]
        rules.is_a?(Hash) ? rules : {}
      end

      def required?
        stored_validation_rules['required'] == true
      end

      def multiple_choices?
        stored_validation_rules['multiple'] == true
      end

      # @return [Array<String>] the values a `choice` field may store
      def choice_values
        written_or_stored_choices.pluck('value')
      end

      private

      def takes_choices?
        field_type_class&.supported_validation_rules&.include?('choices') || false
      end

      # `value` / `label` pairs in order: the list being written, or the rows.
      # Labels are the default-language ones, the form the list is written in.
      def written_or_stored_choices
        return @written_choices.grep(Hash) if @written_choices.is_a?(Array)
        return [] unless takes_choices?

        choices.uniq(&:value).map { |choice| { 'value' => choice.value, 'label' => choice[:label] } }
      end

      # Bounds are stored in the type's canonical form (a UTC date-time, a
      # whole character count), so values compare against them directly. An
      # unparseable bound is left as sent for the validation to name.
      def normalize_validations
        @written_choices = @written_choices.map { |choice| normalize_choice(choice) } if @written_choices.is_a?(Array)

        rules = self[:validations]
        return self[:validations] = nil if rules.blank?
        return unless rules.is_a?(Hash)

        rules = rules.deep_stringify_keys.compact
        rules.delete('regex') if rules['regex'] == ''
        BOUND_RULES.each do |rule|
          next unless rules.key?(rule) && field_type_class

          bound = field_type_class.normalize_validation_bound(rules[rule], store: store, rule: rule)
          rules[rule] = bound unless bound.nil?
        end

        self[:validations] = rules
      end

      def normalize_choice(choice)
        return choice unless choice.is_a?(Hash)

        value = choice['value'].to_s.strip
        label = choice['label'].to_s.strip
        { 'value' => value, 'label' => label.presence || value }
      end

      def validations_must_apply_to_field_type
        rules = self[:validations]
        return add_validations_error(:validations_not_an_object) unless rules.nil? || rules.is_a?(Hash)
        return if field_type_class.nil?

        rules ||= {}

        unknown = rules.keys - ['required', *field_type_class.supported_validation_rules]
        unknown << 'choices' if @written_choices.present? && !takes_choices?
        return add_validations_error(:validation_unknown_rule, rules: unknown.join(', ')) if unknown.any?

        validate_boolean_rules(rules)
        validate_bound_rules(rules)
        validate_written_choices if takes_choices?
        validate_regex_rule(rules['regex']) if rules.key?('regex')
      end

      def validate_boolean_rules(rules)
        (BOOLEAN_RULES & rules.keys).each do |rule|
          add_validations_error(:validation_not_a_boolean, rule: rule) unless [true, false].include?(rules[rule])
        end
      end

      def validate_bound_rules(rules)
        bounds = rules.slice(*BOUND_RULES)
        invalid = bounds.reject { |rule, bound| field_type_class.normalize_validation_bound(bound, store: store, rule: rule) == bound }
        invalid.each_key { |rule| add_validations_error(:validation_invalid_bound, rule: rule) }
        return if invalid.any? || bounds.size < 2

        min, max = bounds.values_at('min', 'max').map { |bound| field_type_class.comparable_bound(bound) }
        add_validations_error(:validation_min_above_max) if min > max
      end

      # Stored choices were checked when they were written.
      def validate_written_choices
        written = @written_choices
        return if written.nil? && persisted?
        return add_validations_error(:validation_choices_required) if written.blank?
        return add_validations_error(:validation_choices_invalid) unless written.is_a?(Array) && written.all? { |choice| storable_choice?(choice) }

        add_validations_error(:validation_choices_not_unique) if choice_values.uniq.size != choice_values.size
      end

      def storable_choice?(choice)
        choice.is_a?(Hash) && choice['value'].present? &&
          choice.values_at('value', 'label').all? { |text| text.to_s.length <= Spree::CustomFieldChoice::TEXT_MAX_LENGTH }
      end

      # Answers whether the rules still listed choices to move.
      def move_stored_choices_to_records
        rules = self[:validations]
        return false unless rules.is_a?(Hash) && rules.key?('choices')

        entries = Array(rules['choices']).map { |choice| normalize_choice(choice) }
        # The rules used to take a choice of any length. One a row cannot hold
        # stays where it is, for a person to shorten, rather than being lost.
        unstorable = entries.reject { |choice| storable_choice?(choice) }
        if unstorable.any?
          raise ArgumentError, "Custom field #{full_key} (#{prefixed_id}) has choices that cannot be stored as records: " \
                               "#{unstorable.map(&:inspect).join(', ')}. A choice needs a value, and its value and label take at most " \
                               "#{Spree::CustomFieldChoice::TEXT_MAX_LENGTH} characters."
        end
        entries = entries.uniq { |choice| choice['value'] }

        transaction do
          if choices.none?
            Spree::CustomFieldChoice.no_touching do
              entries.each_with_index { |entry, position| choices.create!(value: entry['value'], label: entry['label'], position: position) }
            end
          end
          update_columns(validations: rules.except('choices').presence, updated_at: Time.current)
        end
        true
      end

      # A choice is recognized by its `value`: one the list still names keeps
      # its row, and so its translations.
      def store_written_choices
        written = @written_choices
        return unless written.is_a?(Array)
        # A type that takes no choices has no rows to compare an empty list with.
        return if written.empty? && !takes_choices?

        # Two saves adding the same choice at once would each miss the
        # other's row: the second waits here and then finds it. The rows are
        # read with a lock as well, which reads past a snapshot taken earlier
        # in the transaction (MySQL's repeatable read).
        self.class.unscoped.lock.where(id: id).pick(:id)
        rows = Spree::CustomFieldChoice.where(custom_field_definition_id: id).order(:position, :id).lock.to_a
        stored = rows.reverse.index_by(&:value)
        changed = false
        Spree::CustomFieldChoice.no_touching do
          kept = written.each_with_index.map do |entry, position|
            choice = stored[entry['value']] || choices.build(value: entry['value'])
            choice.assign_attributes(label: entry['label'], position: position)
            if choice.changed?
              changed = true
              choice.save!
            end
            choice
          end
          # Every row the list does not keep, a second row of a kept value included.
          removed = rows - kept
          changed ||= removed.any?
          removed.each(&:destroy!)
        end
        choices.reset
        touch if changed && !saved_changes? && !previously_new_record?
      end

      def validate_regex_rule(source)
        add_validations_error(:validation_invalid_regex) unless field_type_class.validation_regex(source)
      end

      # Several stored values have no single sort position.
      def sortable_must_be_single_choice
        return unless sortable? && multiple_choices?

        errors.add(:sortable, :single_choice_only, message: I18n.t('spree.errors.messages.custom_field_sortable_single_choice_only'))
      end

      # A stored list has no single value to fall back to.
      def multiple_must_stay_while_values_hold_several
        return unless will_save_change_to_validations? && !multiple_choices?
        return unless (validations_in_database || {})['multiple'] == true
        # A JSON list of two or more strings has `","` between them.
        return unless custom_fields.where(Spree::CustomField.arel_table[:value].matches('%","%')).exists?

        add_validations_error(:validation_multiple_in_use)
      end

      def multiple_choices_turned_off?
        saved_change_to_validations? && !multiple_choices? && (validations_before_last_save || {})['multiple'] == true
      end

      # Lists of one become bare values, so a single choice sorts by its value.
      def unwrap_single_choice_lists
        custom_fields.where(Spree::CustomField.arel_table[:value].matches('[%')).find_each do |custom_field|
          values = custom_field.chosen_values
          custom_field.update_column(:value, values.first) if values.one?
        end
      end

      def add_validations_error(type, **)
        errors.add(:validations, type, **, message: I18n.t("spree.errors.messages.custom_field_#{type}", **))
      end
    end
  end
end
