module Spree
  # Which custom field definitions a ProductType uses, the order the dashboard
  # renders them in, and which it marks as required. Read live by reference; no
  # values are copied.
  #
  # A row names one of two kinds of field:
  # - a product field, where `required` is advisory: the product form shows a
  #   marker, but nothing rejects a blank value (Spree writes a product and its
  #   custom fields in two steps — see the 2026-08-06 entry in
  #   docs/plans/decisions.md);
  # - a line item field customers fill in when buying the type's products,
  #   where `required` is a checkout requirement on each line that lacks it.
  class ProductTypeCustomFieldDefinition < Spree.base_class
    belongs_to :product_type, class_name: 'Spree::ProductType'
    belongs_to :custom_field_definition, class_name: 'Spree::CustomFieldDefinition'

    validates :custom_field_definition_id, uniqueness: { scope: :product_type_id }
    # On create only: a listed field that later stops being one customers
    # fill in keeps its row, which the merchant removes when they choose.
    validate :custom_field_definition_applies_to_products, on: :create
    validate :custom_field_definition_belongs_to_same_store

    scope :required, -> { where(required: true) }

    # The type's products show the fields customers fill in, so a change here
    # is a change to them: storefront caches revalidate.
    after_commit :touch_products, if: -> { line_item_field? && !skip_product_touch }

    # Set while a type replaces its whole list, which touches its products once.
    attr_accessor :skip_product_touch

    # Whether a type can list a definition: a product's own field, or a line
    # item field customers fill in when buying the type's products.
    #
    # @param definition [Spree::CustomFieldDefinition]
    # @return [Boolean]
    def self.applicable_definition?(definition)
      definition.resource_type == 'Spree::Product' ||
        (definition.resource_type == 'Spree::LineItem' && definition.storefront_writable?)
    end
    scope :ordered, -> { order(:sort_order, :id) }

    # @return [Boolean] whether this row names a field customers fill in on
    #   the lines of the type's products
    def line_item_field?
      custom_field_definition&.resource_type == 'Spree::LineItem'
    end

    # The definition as a product of this type uses it: required when this row
    # or the definition's own rule says so.
    #
    # @return [Spree::CustomFieldDefinition::ForProductType]
    def definition_for_product
      Spree::CustomFieldDefinition::ForProductType.new(custom_field_definition, required_by_product_type: required)
    end

    private

    def touch_products
      Spree::Product.where(product_type_id: product_type_id).touch_all
    end

    # A type describes products, so a definition scoped to another resource
    # (Order, Customer) would render a field the product form can never fill.
    # The one exception is a line item field shoppers can fill in: the type
    # says which products' lines take it.
    def custom_field_definition_applies_to_products
      return if custom_field_definition.blank? || self.class.applicable_definition?(custom_field_definition)

      errors.add(:custom_field_definition, :must_apply_to_products)
    end

    # Both sides are store-owned, so a type may only use its own store's
    # definitions — one from another store would render a field the product
    # form can never save.
    def custom_field_definition_belongs_to_same_store
      return if custom_field_definition.blank? || product_type.blank?
      return if custom_field_definition.store_id == product_type.store_id

      errors.add(:custom_field_definition, :must_belong_to_same_store)
    end
  end
end
