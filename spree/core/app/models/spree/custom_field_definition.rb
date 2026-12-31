module Spree
  class CustomFieldDefinition < Spree.base_class
    has_prefix_id :cfdef

    include Spree::SingleStoreResource
    include Spree::CustomFieldDefinition::SearchCapabilities
    include Spree::SourceColumnTranslatable

    # Record types that took custom fields in 6.0 and are no longer registered,
    # because nothing in the Admin API or the dashboard writes their values.
    # A definition for one is still accepted until Spree 6.6, with a
    # deprecation warning when it is created, and their models keep the
    # concern, so stored values stay attached. An application that wants one
    # for good registers it in `Spree.custom_fields.enabled_resources`.
    DEPRECATED_RESOURCE_TYPES = %w[
      Spree::Address Spree::CreditCard Spree::NewsletterSubscriber Spree::Payment
      Spree::PaymentSource Spree::Refund Spree::StockLevel
    ].freeze

    #
    # Translations
    #
    TRANSLATABLE_FIELDS = %i[label].freeze
    translates_beside_source(*TRANSLATABLE_FIELDS)

    self::Translation.class_eval do
      validates :label, length: { maximum: 255 }
    end

    # What showing a definition reads besides its own row: its choices and,
    # only when another language is being read, the translations of both.
    #
    # @return [Symbol, Array] for `includes`
    def self.display_includes
      reading_translations? ? [:translations, { choices: :translations }] : :choices
    end

    # Definitions are store settings — see Admin::CustomFieldDefinitionsController.
    def self.translation_write_permission
      'write_settings'
    end

    # A choice field's choices are translated alongside their definition.
    def self.translatable_children
      :choices
    end

    #
    # Associations
    #
    has_many :custom_fields, class_name: 'Spree::CustomField', dependent: :destroy
    # A deleted field leaves the product types that listed it.
    has_many :product_type_custom_field_definitions, class_name: 'Spree::ProductTypeCustomFieldDefinition', dependent: :destroy

    #
    # Validations
    #
    validates :namespace, :key, :label, :resource_type, presence: true
    validates :resource_type, presence: true, inclusion: { in: :valid_available_resources }
    validates :key, uniqueness: { scope: spree_base_uniqueness_scope + [:store_id, :resource_type, :namespace] }
    validate :field_type_input_must_be_recognized
    validate :field_type_must_be_available
    validate :field_type_and_resource_type_must_not_change, on: :update
    validate :storefront_writable_must_be_allowed, if: :storefront_writable?

    # Products show the line item fields their types list, so an edit to one
    # is an edit to them: storefront caches revalidate.
    after_update_commit :touch_products_taking_field, if: -> { resource_type == 'Spree::LineItem' }
    validate :collection_condition_must_suit_field, if: :collection_condition?
    after_commit :regenerate_custom_field_collections, if: :collection_rules_affected?

    #
    # Scopes
    #
    scope :for_resource_type, ->(resource_type) { where(resource_type: resource_type) }
    scope :storefront_visible, -> { where(storefront_visible: true) }
    scope :admin_only, -> { where(storefront_visible: false) }
    scope :storefront_writable, -> { where(storefront_writable: true) }
    # The customer's own fields, and the company's where the store lets a
    # business register.
    scope :asked_at_sign_up, lambda { |store|
      for_resource_type([Spree.customer_class.to_s, ('Spree::Company' if store.preferred_company_registration)].compact)
    }

    #
    # Callbacks
    #
    # The API names resources by shorthand (`product`); the column keeps the
    # class name the custom fields themselves are stored under. Also applies to
    # `where(resource_type:)`, so finders accept either.
    normalizes :resource_type, with: lambda { |value|
      Spree::Base.polymorphic_type_for(value, available_resources + DEPRECATED_RESOURCE_TYPES) || value
    }
    normalizes :key, with: ->(value) { value.to_s.parameterize.underscore.strip }
    normalizes :namespace, with: ->(value) { value.to_s.parameterize.underscore.strip }
    before_validation :set_default_type, if: -> { self[:field_type].blank? }, on: :create
    before_create :warn_about_deprecated_resource_type
    before_validation :set_label_from_key, if: -> { label.blank? }, on: :create
    before_validation :set_filter_key

    # After the callbacks above: rules are normalized for the type the
    # definition ends up with.
    include Spree::CustomFieldDefinition::ValidationRules

    #
    # Ransack
    #
    self.whitelisted_ransackable_attributes = %w[
      key namespace label resource_type field_type storefront_visible storefront_writable searchable sortable collection_condition
    ]
    # The Store API lists writable fields only, and storefronts pick them by resource.
    self.private_ransackable_attributes = {
      store: %w[label field_type storefront_visible storefront_writable searchable sortable collection_condition]
    }

    # Both columns store class names; filters take the short names clients see.
    def self.api_type_resolver(attribute)
      case attribute
      when 'resource_type' then ->(api_type) { normalize_value_for(:resource_type, api_type) }
      when 'field_type' then ->(api_type) { Spree::CustomField::TYPE_TOKENS[api_type] }
      else super
      end
    end
    search_by :namespace, :key, :label

    # API-facing token for the STI subclass name stored in the `field_type`
    # column. Reader returns the registered token (`short_text`); writer
    # accepts either the token or the class-name form, which is what the
    # column itself holds.
    def field_type
      Spree::CustomField::TYPE_CLASS_TO_TOKEN[self[:field_type]] || self[:field_type]
    end

    def field_type=(value)
      string_value = value.to_s
      mapped = Spree::CustomField::TYPE_TOKENS[string_value]
      # An input is "recognized" when it's a known token (mapped to a class) or
      # any registered class name — extensions register their own types, which
      # have no token. Anything else gets surfaced as an error on `field_type`
      # so API clients get a token-vocabulary message instead of a raw
      # class-name inclusion error.
      @field_type_input_recognized = !mapped.nil? || valid_available_types.include?(string_value)
      super(mapped || value)
    end

    # The raw STI class name stored in the column, as opposed to the API token
    # returned by {#field_type}.
    # @return [String]
    def field_type_class_name
      self[:field_type]
    end

    # @return [Class, nil] the registered custom field class for this type
    def field_type_class
      self.class.type_class(field_type_class_name)
    end

    # @param class_name [String, nil] as the `field_type` and `type` columns store it
    # @return [Class, nil] the registered custom field class of that name
    def self.type_class(class_name)
      available_types.find { |type| type.name == class_name }
    end

    #
    # Deprecated 6.0 column names, removed in 6.3
    #
    def name
      Spree::Deprecation.warn('#name is deprecated and will be removed in Spree 6.3. Use #label instead.')
      label
    end

    def name=(value)
      Spree::Deprecation.warn('#name= is deprecated and will be removed in Spree 6.3. Use #label= instead.')
      self.label = value
    end

    def metafield_type
      Spree::Deprecation.warn(
        '#metafield_type is deprecated and will be removed in Spree 6.3. ' \
        'Use #field_type (which returns an API token) or #field_type_class_name instead.'
      )
      field_type_class_name
    end

    def metafield_type=(value)
      Spree::Deprecation.warn('#metafield_type= is deprecated and will be removed in Spree 6.3. Use #field_type= instead.')
      self.field_type = value
    end

    # The tri-state display_on collapsed into the storefront_visible boolean;
    # 'front_end' folds into visible since it never meant hidden-from-storefront.
    def display_on
      Spree::Deprecation.warn('#display_on is deprecated and will be removed in Spree 6.3. Use #storefront_visible instead.')
      storefront_visible? ? 'both' : 'back_end'
    end

    def display_on=(value)
      Spree::Deprecation.warn('#display_on= is deprecated and will be removed in Spree 6.3. Use #storefront_visible= instead.')
      self.storefront_visible = value.to_s != 'back_end'
    end

    # What a definition can be attached to: every registered resource, named
    # as the API names it, so a client renders a picker rather than carrying
    # its own list that drifts from the registry.
    #
    # @return [Array<Hash{Symbol => Object}>] `resource_type` shorthand, `name`, and whether
    #   shoppers may fill in its fields (`storefront_writable`)
    def self.enabled_resource_types
      # Through `available_resources`, not the registry directly: that is the
      # accessor the rest of the class reads, so discovery and validation
      # cannot disagree about what a host app has made available.
      Array(available_resources).compact.map do |resource|
        { resource_type: Spree::Base.polymorphic_api_type(resource), name: resource.to_s.demodulize.titleize.pluralize,
          storefront_writable: storefront_writable_resource_types.include?(resource.to_s) }
      end.uniq { |entry| entry[:resource_type] }.sort_by { |entry| entry[:name] }
    end

    # What shoppers may write: an order's fields at checkout, a customer's at
    # registration and from their account, a line item's when they buy a
    # product whose type lists the field, and a company's when they
    # register it and from its profile.
    #
    # @return [Array<String>] class names
    def self.storefront_writable_resource_types
      ['Spree::Order', Spree.customer_class.to_s, 'Spree::LineItem', 'Spree::Company']
    end

    # Returns the full key with namespace
    # @return [String] eg. custom.id
    def full_key
      "#{namespace}.#{key}"
    end

    # Returns the CSV header name for this custom field
    # @return [String] eg. custom_field.custom.id
    def csv_header_name
      "custom_field.#{full_key}"
    end

    # Returns the available types
    # @return [Array<Class>]
    def self.available_types
      Spree.custom_fields.types
    end

    # Returns the available resources
    # @return [Array<Class>]
    def self.available_resources
      Spree.custom_fields.enabled_resources
    end

    private

    # A field type change alters how a rule compares the stored values.
    def collection_rules_affected?
      return collection_condition? if destroyed?

      saved_change_to_collection_condition? || (collection_condition? && saved_change_to_field_type?)
    end

    def regenerate_custom_field_collections
      Spree::Collection.automatic.where(store_id: store_id).with_rule_types(Spree::CollectionRule.reading(:custom_fields)).
        find_each(&:enqueue_regenerate_products)
    end

    # Collection rules compare product fields as text, numbers or booleans.
    def collection_condition_must_suit_field
      return if resource_type == 'Spree::Product' && field_type.in?(%w[short_text long_text number boolean])

      errors.add(:collection_condition, :invalid)
    end

    def touch_products_taking_field
      Spree::Product.where(product_type_id: product_type_custom_field_definitions.select(:product_type_id)).touch_all
    end

    def valid_available_types
      self.class.available_types.map(&:to_s)
    end

    def field_type_input_must_be_recognized
      return if @field_type_input_recognized.nil? || @field_type_input_recognized

      tokens = Spree::CustomField::TYPE_TOKENS.keys.join(', ')
      errors.add(:field_type, :unknown_custom_field_type, types: tokens,
                 message: I18n.t('spree.errors.messages.unknown_custom_field_type', types: tokens))
    end

    # Validates the stored class name, not the token the reader returns.
    def field_type_must_be_available
      class_name = field_type_class_name
      return errors.add(:field_type, :blank) if class_name.blank?
      return if valid_available_types.include?(class_name)

      errors.add(:field_type, :inclusion)
    end

    # Stored values were written and checked as this type, on this resource;
    # changing either would leave them misread or unreachable.
    def field_type_and_resource_type_must_not_change
      %i[field_type resource_type].each do |attribute|
        next unless will_save_change_to_attribute?(attribute)

        errors.add(attribute, :cannot_change, message: I18n.t('spree.errors.messages.custom_field_type_cannot_change'))
      end
    end

    # A field a shopper writes but cannot read back would be a form that
    # forgets what was typed into it.
    def storefront_writable_must_be_allowed
      unless self.class.storefront_writable_resource_types.include?(resource_type)
        errors.add(:storefront_writable, :resource_not_storefront_writable,
                   message: I18n.t('spree.errors.messages.custom_field_resource_not_storefront_writable'))
      end
      unless field_type_class&.storefront_writable?
        errors.add(:storefront_writable, :field_type_not_storefront_writable,
                   message: I18n.t('spree.errors.messages.custom_field_type_not_storefront_writable'))
      end
      return if storefront_visible?

      errors.add(:storefront_writable, :requires_storefront_visible,
                 message: I18n.t('spree.errors.messages.custom_field_writable_requires_visible'))
    end

    def valid_available_resources
      self.class.available_resources.map(&:to_s) | DEPRECATED_RESOURCE_TYPES
    end

    def warn_about_deprecated_resource_type
      return if self.class.available_resources.map(&:to_s).include?(resource_type)

      Spree::Deprecation.warn(
        "Custom fields on #{resource_type} are deprecated and will be removed in Spree 6.6. Keep integration data in metadata, " \
        "or keep the type by adding #{resource_type} to Rails.application.config.spree.custom_fields.enabled_resources."
      )
    end

    def set_default_type
      self[:field_type] ||= Spree.custom_fields.types.first.to_s
    end

    def set_label_from_key
      self.label ||= key.titleize
    end

    # Kept in step with namespace and key, so renaming either moves the
    # sort/filter identifier with it rather than leaving a stale one that no
    # listing can address.
    #
    # A stored value is left alone while both segments stay put. Two splits can
    # flatten to one key, and the upgrade migration resolves such a pair by
    # suffixing the later row; recomputing on an unrelated edit would undo that
    # and leave the row permanently unsaveable.
    def set_filter_key
      return if self[:filter_key].present? && !namespace_changed? && !key_changed?

      self.filter_key = computed_filter_key
    end
  end
end
