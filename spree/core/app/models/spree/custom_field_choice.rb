module Spree
  # One option of a `choice` custom field. A field stores the choice's
  # `value`; `label` is what is shown, and is translated per language.
  #
  # Choices are written through their definition's `validations.choices`,
  # which names each by its `value`.
  class CustomFieldChoice < Spree.base_class
    has_prefix_id :cfchoice

    include Spree::SourceColumnTranslatable
    include Spree::CustomFieldDefinitionOwned

    # The most a value or a label holds, in any language.
    TEXT_MAX_LENGTH = 255

    TRANSLATABLE_FIELDS = %i[label].freeze
    translates_beside_source(*TRANSLATABLE_FIELDS)

    self::Translation.class_eval do
      validates :label, length: { maximum: TEXT_MAX_LENGTH }
    end

    # Choices are part of their definition, a store setting.
    def self.translation_write_permission
      'write_settings'
    end

    #
    # Associations
    #
    belongs_to :custom_field_definition, class_name: 'Spree::CustomFieldDefinition', touch: true, inverse_of: :choices

    #
    # Validations
    #
    validates :value, presence: true, length: { maximum: TEXT_MAX_LENGTH }
    validates :label, length: { maximum: TEXT_MAX_LENGTH }
  end
end
