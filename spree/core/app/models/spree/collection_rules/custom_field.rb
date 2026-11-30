module Spree
  module CollectionRules
    # Products whose custom field matches the value. Only definitions marked
    # `collection_condition` can be used. Text fields compare as text, number
    # fields as numbers, boolean fields by equality.
    class CustomField < Spree::CollectionRule
      TEXT_POLICIES = %w[is_equal_to is_not_equal_to contains does_not_contain starts_with ends_with].freeze
      NUMBER_POLICIES = %w[is_equal_to is_not_equal_to greater_than less_than].freeze
      BOOLEAN_POLICIES = %w[is_equal_to is_not_equal_to].freeze
      PLAIN_DECIMAL = '^-?[0-9]+([.][0-9]+)?$'.freeze

      reads :custom_fields

      preference :custom_field_definition_id, :string

      # Checked when the definition is chosen: a field later taken out of
      # collection rules leaves the rule matching nothing, not unsaveable.
      validate :definition_must_be_a_collection_condition, if: -> { collection && (new_record? || will_save_change_to_preferences?) }
      validate :match_policy_must_suit_field_type, if: :definition

      def self.match_policies
        (TEXT_POLICIES + NUMBER_POLICIES).uniq
      end

      # The definition, named by its prefixed id and looked up in the store.
      #
      # @return [Spree::CustomFieldDefinition, nil]
      def definition
        return if collection.nil? || preferred_custom_field_definition_id.blank?

        @definition = nil if @definition && @definition.prefixed_id != preferred_custom_field_definition_id
        @definition ||= store.custom_field_definitions.
                        where(resource_type: 'Spree::Product', collection_condition: true).
                        find_by_prefix_id(preferred_custom_field_definition_id)
      end

      def apply(scope)
        return scope.none if definition.nil?

        fields = Spree::CustomField.where(resource_type: 'Spree::Product', custom_field_definition_id: definition.id)
        match(scope, Spree::Product.where(id: fields.where(value_condition).select(:resource_id)))
      end

      private

      # Stored values are text. A blank or stale one would make a bare cast
      # fail for every row, so only plain decimals are cast and compared.
      def number_condition
        target = decimal(value)
        return '1 = 0' if target.nil?

        operator = { 'greater_than' => '>', 'less_than' => '<' }.fetch(match_policy, '=')
        # Named: the pattern in the SQL holds question marks of its own.
        ["#{plain_decimal("#{Spree::CustomField.quoted_table_name}.value")} #{operator} :target", { target: target }]
      end

      # The column as a number where it holds a plain decimal, else NULL.
      def plain_decimal(column)
        case Spree::CustomField.connection.adapter_name
        when /mysql|trilogy/i
          "CASE WHEN #{column} REGEXP '#{PLAIN_DECIMAL}' THEN CAST(#{column} AS DECIMAL(65, 30)) END"
        when /sqlite/i
          # No regular expressions: digits, a dot and a minus sign is as close as GLOB gets.
          "CASE WHEN #{column} <> '' AND #{column} NOT GLOB '*[^0-9.-]*' THEN CAST(#{column} AS REAL) END"
        else
          "CASE WHEN #{column} ~ '#{PLAIN_DECIMAL}' THEN CAST(#{column} AS numeric) END"
        end
      end

      def decimal(text)
        BigDecimal(text.to_s)
      rescue ArgumentError
        nil
      end

      def value_condition
        column = Spree::CustomField.arel_table[:value]

        case definition.field_type
        when 'number'
          number_condition
        when 'boolean'
          column.eq(ActiveModel::Type::Boolean.new.cast(value).to_s)
        else
          column.matches(like_pattern, '\\')
        end
      end

      def definition_must_be_a_collection_condition
        errors.add(:preferences, :invalid) if definition.nil?
      end

      def match_policy_must_suit_field_type
        allowed = case definition.field_type
                  when 'number' then NUMBER_POLICIES
                  when 'boolean' then BOOLEAN_POLICIES
                  else TEXT_POLICIES
                  end
        errors.add(:match_policy, :inclusion) unless allowed.include?(match_policy)
        errors.add(:value, :not_a_number) if definition.field_type == 'number' && !value.to_s.match?(/\A-?\d+(\.\d+)?\z/)
      end
    end
  end
end
