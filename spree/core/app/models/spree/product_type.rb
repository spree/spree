module Spree
  class ProductType < Spree.base_class
    has_prefix_id :pt

    include Spree::HasCustomFields
    include Spree::Metadata
    include Spree::TranslatableResource
    include Spree::SingleStoreResource

    TRANSLATABLE_FIELDS = %i[name].freeze
    translates(*TRANSLATABLE_FIELDS, column_fallback: Spree.mobility_column_fallback)

    # Creation-time template only: stamped onto the product when it is
    # created with this type, never managed through it afterwards — the same
    # doctrine as every other type-driven attribute. Nil means the store's
    # default profile.
    belongs_to :delivery_profile, class_name: 'Spree::DeliveryProfile', optional: true

    has_many :option_type_product_types, class_name: 'Spree::OptionTypeProductType', dependent: :destroy
    has_many :option_types, through: :option_type_product_types, class_name: 'Spree::OptionType'

    has_many :product_type_categories, class_name: 'Spree::ProductTypeCategory', dependent: :destroy
    has_many :categories, through: :product_type_categories, class_name: 'Spree::Category'

    has_many :product_type_custom_field_definitions, -> { ordered },
             class_name: 'Spree::ProductTypeCustomFieldDefinition', dependent: :destroy, inverse_of: :product_type
    has_many :custom_field_definitions, through: :product_type_custom_field_definitions,
             class_name: 'Spree::CustomFieldDefinition'

    # restrict, not nullify — removing a product's type (deletion included) would
    # invalidate its type-driven data, so types in use cannot be deleted
    has_many :products, class_name: 'Spree::Product', dependent: :restrict_with_error

    validate :pending_custom_field_definitions_must_apply, if: -> { @pending_custom_field_definitions }
    after_save :apply_pending_custom_field_definitions, if: -> { @pending_custom_field_definitions }

    validates :name, presence: true, uniqueness: { case_sensitive: false, scope: :store_id }
    validates :store, presence: true

    self.whitelisted_ransackable_attributes = %w[name]
    search_by :name
    self.whitelisted_ransackable_associations = %w[option_types]

    # Replace-set writer for the flat API payload. Each entry is
    # `{ id: 'cfdef_…', required: true, sort_order: 0 }` — rows not listed are
    # removed from the type. Editing the list never touches products; the form
    # is generated from it live.
    #
    # @param rows [Array<Hash>, nil]
    # @return [void]
    def custom_field_definitions=(rows)
      # A new assignment replaces whatever an earlier, refused one left pending.
      @resolved_custom_field_definitions = nil
      @pending_custom_field_definitions = nil
      return super if rows.blank? || rows.first.is_a?(Spree::CustomFieldDefinition)

      @pending_custom_field_definitions = Array(rows).map { |row| row.to_h.with_indifferent_access }
    end

    # @return [Array<String>] prefixed option type ids, encoded from the ids to
    #   avoid hydrating the records just to serialize them
    def option_type_prefixed_ids
      option_type_ids.map { |id| Spree::OptionType.prefixed_id_for(id) }
    end

    # @return [Array<String>] prefixed category ids
    def category_prefixed_ids
      category_ids.map { |id| Spree::Category.prefixed_id_for(id) }
    end


    private

    # Resolved and checked before the save, so a row the type cannot take
    # refuses the whole write with the type's errors rather than being dropped
    # after the save has already answered. Ids arrive prefixed from the API and
    # raw from console/importer callers, so each row is resolved once here and
    # carried through to the apply step.
    #
    # Resolved through the type's own store: definitions are store-owned, so
    # another store's id is unknown here rather than a join that fails
    # silently on save.
    def pending_custom_field_definitions_must_apply
      # Resolved afresh on every validation, so a retry sees a definition fixed since.
      @resolved_custom_field_definitions = nil
      listed_ids = nil

      resolved_custom_field_definitions.each do |definition, row|
        if definition.nil?
          errors.add(:custom_field_definitions, :unknown_custom_field_definition,
                     message: I18n.t('spree.errors.messages.product_type_unknown_custom_field_definition', id: row[:id]))
        # A field the type already lists stays, even after it stopped being
        # one customers fill in, so the rest of the type can still be edited.
        elsif !Spree::ProductTypeCustomFieldDefinition.applicable_definition?(definition) &&
              (listed_ids ||= product_type_custom_field_definitions.pluck(:custom_field_definition_id)).exclude?(definition.id)
          errors.add(:custom_field_definitions, :custom_field_definition_not_for_product_type,
                     message: I18n.t('spree.errors.messages.product_type_custom_field_definition_not_applicable', key: definition.key))
        end
      end
    end

    def resolved_custom_field_definitions
      @resolved_custom_field_definitions ||= @pending_custom_field_definitions.map do |row|
        [store&.custom_field_definitions&.find_by_prefix_id(row[:id]), row]
      end
    end

    # Applied after save so a newly created type has an id to join against. A
    # save that skipped validation applies only the rows that resolve.
    def apply_pending_custom_field_definitions
      resolved = resolved_custom_field_definitions.select { |definition, _row| definition }
      @pending_custom_field_definitions = nil
      @resolved_custom_field_definitions = nil

      definition_ids = resolved.map { |definition, _row| definition.id }
      # The type's products are touched once below, not once per row.
      removed = product_type_custom_field_definitions.where.not(custom_field_definition_id: definition_ids).to_a
      removed.each { |join| join.skip_product_touch = true }.each(&:destroy)

      existing_joins = product_type_custom_field_definitions.index_by(&:custom_field_definition_id)

      written = resolved.each_with_index.map do |(definition, row), index|
        join = existing_joins[definition.id] ||
               product_type_custom_field_definitions.build(custom_field_definition_id: definition.id)
        join.required = ActiveModel::Type::Boolean.new.cast(row[:required]) || false
        join.sort_order = row[:sort_order] || index
        join.skip_product_touch = true
        join.save
        join
      end

      products.touch_all if (removed + written).any?(&:line_item_field?)
      product_type_custom_field_definitions.reset
    end

  end
end
