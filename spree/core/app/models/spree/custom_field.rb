module Spree
  class CustomField < Spree.base_class
    # Map of API-facing tokens to Ruby STI class names. The wire format is the
    # token (`short_text`); the database column stores the class name. Reads
    # translate to the token via `field_type`; writes accept either form.
    # Plugin-defined types fall through to the raw class name until a
    # registration API lands.
    TYPE_TOKENS = {
      'short_text' => 'Spree::CustomFields::ShortText',
      'long_text' => 'Spree::CustomFields::LongText',
      'rich_text' => 'Spree::CustomFields::RichText',
      'number' => 'Spree::CustomFields::Number',
      'boolean' => 'Spree::CustomFields::Boolean',
      'json' => 'Spree::CustomFields::Json',
      'date' => 'Spree::CustomFields::Date',
      'date_time' => 'Spree::CustomFields::DateTime',
      'choice' => 'Spree::CustomFields::Choice'
    }.freeze
    TYPE_CLASS_TO_TOKEN = TYPE_TOKENS.invert.freeze

    # Array form consumed by serializers via
    # `typelize field_type: Spree::CustomField::FIELD_TYPE_TOKENS`. Typelizer
    # emits a string-literal union in TypeScript and `{type: string, enum: […]}`
    # in OpenAPI (string-array form was added in typelizer 0.10.0).
    FIELD_TYPE_TOKENS = TYPE_TOKENS.keys.freeze

    # Whether CustomFieldDefinition may enable `searchable` / `sortable` for
    # this STI type. Used only by definition validations (not by SearchProvider
    # indexing). Defaults to false; subclasses override (e.g. ShortText).
    def self.searchable?
      false
    end

    def self.sortable?
      false
    end

    # Whether values of this type are text shown to shoppers, and so worth
    # translating. A choice stores its choice's `value`; the label is
    # translated on the choice.
    def self.translatable?
      false
    end

    # Whether shoppers may fill in a field of this type. JSON and rich text
    # are structure and markup a storefront form cannot collect.
    def self.storefront_writable?
      false
    end

    # Rules a definition of this type may set in `validations`, besides
    # `required`, which every type takes.
    #
    # @return [Array<String>]
    def self.supported_validation_rules
      []
    end

    # The canonical form of a `min` / `max` rule, the one values are compared
    # against.
    #
    # @param value [Object] the bound as sent
    # @param store [Spree::Store, nil] the definition's store, for its time zone
    # @param rule [String, nil] `min` or `max`
    # @return [Object, nil] nil when the bound is not valid for this type
    def self.normalize_validation_bound(_value, **)
      nil
    end

    # A normalized bound in a form that compares with another.
    def self.comparable_bound(bound)
      bound
    end

    # Rows are mostly built from a definition rather than a `type`
    # (`find_or_initialize_by(custom_field_definition_id:)`, nested
    # attributes), so the definition picks the typed subclass. Without it a new
    # row would skip its type's parsing and validations until it was reloaded.
    def self.subclass_from_attributes(attributes)
      super || (custom_field_class_from_definition(attributes) if base_class?)
    end
    private_class_method :subclass_from_attributes

    def self.custom_field_class_from_definition(attributes)
      attributes = attributes.to_h if attributes.respond_to?(:permitted?)
      return unless attributes.is_a?(Hash)

      attributes = attributes.with_indifferent_access
      return attributes[:custom_field_definition].try(:field_type_class) if attributes[:custom_field_definition]

      id = attributes[:custom_field_definition_id].to_s
      return if id.blank?

      # Only the type is read, to pick the class. Whether this record may use
      # the definition is custom_field_definition_must_belong_to_the_resource_store's call.
      id = Spree::CustomFieldDefinition.decode_prefixed_id(id) if Spree::PrefixedId.prefixed_id?(id)
      class_name = Spree::CustomFieldDefinition.where(id: id).pick(:field_type)
      Spree::CustomFieldDefinition.type_class(class_name)
    end
    private_class_method :custom_field_class_from_definition

    has_prefix_id :cf

    include Spree::SourceColumnTranslatable
    include Spree::CustomFieldDefinitionOwned

    #
    # Translations
    #
    TRANSLATABLE_FIELDS = %i[value].freeze
    translates_beside_source(*TRANSLATABLE_FIELDS)

    # One table holds the translations of every type, so plain text is left
    # alone and only rich text is sanitized.
    self::Translation.class_eval do
      include Spree::SanitizableRichText

      normalizes :value, with: ->(value) { value.to_s.strip }
      sanitizes_rich_text :value, if: -> { translated_model.class.translatable_rich_text_fields.include?(:value) }
    end

    #
    # Associations
    #
    belongs_to :resource, polymorphic: true, touch: true
    belongs_to :custom_field_definition, class_name: 'Spree::CustomFieldDefinition'

    # Before the translations are read to be destroyed with the value: one
    # being written at that moment is then deleted too, or refused. See
    # {.delete_all_with_translations}.
    before_destroy :lock_before_destroying_translations, prepend: true, if: -> { persisted? && translatable? }

    # The value is its own row and only touches its record, and a touch
    # publishes no update event, so the record whose payload carries the
    # value is told the touch is an update.
    after_destroy :note_owner_update_for_events
    after_save :note_owner_update_for_events, if: :saved_changes?
    after_rollback :forget_owner_update_for_events

    after_commit -> { resource.auto_match_collections(changed: [:custom_fields]) },
                 if: -> { resource.is_a?(Spree::Product) && custom_field_definition&.collection_condition? }

    # API-facing form of the STI `type` column. Returns the token
    # (`short_text`) when the row's type is a registered built-in; falls
    # through to the raw class name for plugin types.
    #
    # `self[:type]` reads the raw column to bypass AR's STI reader (which
    # returns the resolved class constant, not a string).
    def field_type
      TYPE_CLASS_TO_TOKEN[self[:type]] || self[:type]
    end

    #
    # Delegations
    #
    delegate :key, :full_key, :label, :storefront_visible, to: :custom_field_definition, allow_nil: true

    #
    # Callbacks
    #
    before_validation :set_type_from_custom_field_definition, on: :create

    #
    # Validations
    #
    validates :type, :resource, :value, presence: true
    validates :custom_field_definition_id, uniqueness: { scope: [:resource_type, :resource_id] }
    validate :type_must_match_custom_field_definition
    validate :resource_type_must_match_custom_field_definition
    validate :custom_field_definition_must_belong_to_the_resource_store
    # New writes only: a value that met the rules when it was saved stays
    # readable after a rule changes, and is checked again when rewritten.
    validate :written_value_must_follow_definition_rules, if: lambda {
      custom_field_definition && self[:value].present? && (new_record? || will_save_change_to_attribute?(:value))
    }
    validate :translations_must_follow_definition_rules, if: -> { custom_field_definition && association(:translations).loaded? }

    #
    # Scopes
    #
    scope :storefront_visible, -> { joins(:custom_field_definition).merge(Spree::CustomFieldDefinition.storefront_visible) }
    scope :admin_only, -> { joins(:custom_field_definition).merge(Spree::CustomFieldDefinition.admin_only) }
    scope :storefront_writable, -> { joins(:custom_field_definition).merge(Spree::CustomFieldDefinition.storefront_writable) }
    scope :with_key, ->(namespace, key) {
      joins(:custom_field_definition).
        where(Spree::CustomFieldDefinition.table_name => { namespace: namespace, key: key })
    }
    scope :translatable, -> { where(type: Spree.custom_fields.types.select(&:translatable?).map(&:name)) }

    # What a list of values needs loaded to be shown without a query per
    # value or per choice field: each one's definition with the choices it
    # offers and, only when another language is being read, the translations
    # of all three.
    #
    # @return [Hash, Array] for `includes`
    def self.display_includes
      definition = { custom_field_definition: Spree::CustomFieldDefinition.display_includes }

      reading_translations? ? [:translations, definition] : definition
    end

    # Deletes the values of a relation without loading them, translations
    # included, which a plain `delete_all` would leave behind.
    #
    # The values are locked first, as {#upsert_translations} locks the one it
    # writes: a translation saved while a customer is being erased is either
    # deleted here or refused there, never left without its value.
    #
    # @return [Integer] how many values were deleted
    def self.delete_all_with_translations
      transaction do
        ids = unscope(:includes).lock.pluck(:id)
        self::Translation.where(spree_custom_field_id: ids).delete_all
        unscoped.where(id: ids).delete_all
      end
    end

    # No one permission guards every value: it is asked of the record, see
    # {#translation_write_permission}.
    def self.translation_write_permission; end

    # Values are read with the record they are on, never listed together.
    def self.translations_listed_store_wide?
      false
    end

    delegate :translatable?, to: :class

    # A value is guarded by its record's permission: a product's by
    # `write_products`, a store's by `write_settings`.
    #
    # @return [String]
    def translation_write_permission
      "write_#{Spree::Translations.permission_resource_name(translation_owner.class)}"
    end

    # A value is translated by whoever may update the record it is on.
    def translation_owner
      resource
    end

    # The row's name in a translation editor: the field's, in the language the editor is read in.
    def translation_label
      label
    end

    # @raise [ActiveRecord::RecordInvalid] for a type whose values are not text
    # @raise [ActiveRecord::RecordNotFound] when the value was deleted meanwhile
    def upsert_translations(values)
      # A row built before its definition was assigned is still an instance of
      # the base class. Its type's own class holds the rules and the sanitizing.
      if self.class.base_class? && persisted?
        typed = self.class.find(id)
        return typed.upsert_translations(values) unless typed.class.base_class?
      end
      return self if values.blank?
      return transaction { lock_for_translation! && super } if translatable?

      errors.add(:base, :custom_field_not_translatable,
                 message: I18n.t('spree.errors.messages.custom_field_not_translatable', label: label))
      raise ActiveRecord::RecordInvalid, self
    end

    def serialize_value
      value
    end

    # The value as plain text, for exports and feeds that cannot carry
    # structure.
    def text_value
      value.to_s
    end

    def csv_value
      text_value
    end

    # The value as plain text to show: a choice's labels, a boolean's Yes or
    # No, rich text without its markup. Dates stay ISO 8601, for the reader to
    # format in their zone.
    def display_value
      text_value
    end

    #
    # Deprecated 6.0 names, removed in 6.3
    #
    def metafield_definition
      Spree::Deprecation.warn('#metafield_definition is deprecated and will be removed in Spree 6.3. Use #custom_field_definition instead.')
      custom_field_definition
    end

    def metafield_definition_id
      Spree::Deprecation.warn('#metafield_definition_id is deprecated and will be removed in Spree 6.3. Use #custom_field_definition_id instead.')
      custom_field_definition_id
    end

    def metafield_definition_id=(value)
      Spree::Deprecation.warn('#metafield_definition_id= is deprecated and will be removed in Spree 6.3. Use #custom_field_definition_id= instead.')
      self.custom_field_definition_id = value
    end

    def metafield_definition=(value)
      Spree::Deprecation.warn('#metafield_definition= is deprecated and will be removed in Spree 6.3. Use #custom_field_definition= instead.')
      self.custom_field_definition = value
    end

    def name
      Spree::Deprecation.warn('#name is deprecated and will be removed in Spree 6.3. Use #label instead.')
      label
    end

    private

    # Only a storefront-visible value is in the payload, and only a touch
    # that happens commits the owner.
    def note_owner_update_for_events
      @event_owner = nil
      return if resource.nil? || resource.no_touching? || !custom_field_definition&.storefront_visible?

      resource.storefront_custom_fields.reset
      @event_owner = resource.custom_fields_event_owner
      @event_owner&.note_child_update_for_events
    end

    def forget_owner_update_for_events
      @event_owner&.retract_child_update_for_events
    end

    def written_value_must_follow_definition_rules
      in_source_language { value_must_follow_definition_rules }
    end

    # Types that take `min` / `max` or `choices` check the value here.
    def value_must_follow_definition_rules; end

    def lock_before_destroying_translations
      self.class.unscoped.lock.where(id: id).pick(:id)
      translations.reset
    end

    # See {.delete_all_with_translations}.
    def lock_for_translation!
      self.class.unscoped.lock.where(id: id).pick(:id) || raise(ActiveRecord::RecordNotFound.new(nil, self.class.name, 'id', id))
    end

    # A translation is shown in place of the value, so the same rules bind it.
    def translations_must_follow_definition_rules
      translations.each do |translation|
        next unless translation.changed? && translation.value.present?

        Mobility.with_locale(translation.locale) { value_must_follow_definition_rules }
      end
    end

    # @return [Hash{String => Object}]
    def definition_rules
      custom_field_definition.stored_validation_rules
    end

    # Adds the `min` / `max` errors, comparing +comparable+ against each bound
    # as +bound+ reads it.
    def add_bound_errors(comparable, below:, above:, bound: :itself.to_proc)
      min, max = definition_rules.values_at('min', 'max')
      add_value_error(below, min) if min && comparable < bound.call(min)
      add_value_error(above, max) if max && comparable > bound.call(max)
    end

    def add_value_error(type, bound)
      values = { bound: bound }
      # Rails' own length codes read their limit as `count`, the name a client
      # translating the code interpolates.
      values[:count] = bound if %i[too_long too_short].include?(type)
      errors.add(:value, type, **values, message: I18n.t("spree.errors.messages.custom_field_#{type}", bound: bound))
    end

    def set_type_from_custom_field_definition
      return if custom_field_definition.blank?

      self.type ||= custom_field_definition.field_type_class_name
    end

    def type_must_match_custom_field_definition
      return if custom_field_definition.blank?

      unless type == custom_field_definition.field_type_class_name
        errors.add(:type, :custom_field_definition_mismatch,
                   message: I18n.t('spree.errors.messages.custom_field_definition_mismatch'))
      end
    end

    # A definition belongs to one resource type; attaching it to a different
    # one produces a row no lookup for either type would return. An STI row
    # stores its base class in the polymorphic column while the definition
    # names the subclass, so compare against the definition's base class too.
    def resource_type_must_match_custom_field_definition
      return if custom_field_definition.blank? || resource_type.blank?

      definition_type = custom_field_definition.resource_type
      return if resource_type == definition_type
      # A record may hold another's fields: a cart holds its order's until checkout completes.
      return if resource_type.safe_constantize.try(:custom_field_definition_resource_type) == definition_type
      return if definition_type.safe_constantize&.base_class&.name == resource_type

      errors.add(:resource_type, :custom_field_definition_mismatch,
                 message: I18n.t('spree.errors.messages.custom_field_definition_mismatch'))
    end

    # Definitions are store-owned, so a record may only carry its own store's.
    # Rails' `custom_fields_attributes=` assigns the id straight onto the row
    # without passing the store-scoped resolver, so this is what covers it.
    # A global resource — a customer, an address — has no store_id and is
    # skipped: it can carry a field defined by any store it deals with.
    def custom_field_definition_must_belong_to_the_resource_store
      return if custom_field_definition.blank? || resource.try(:store_id).blank?
      return if custom_field_definition.store_id == resource.store_id

      errors.add(:custom_field_definition, :must_belong_to_same_store)
    end
  end
end
