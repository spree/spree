module Spree
  module Api
    module V3
      module Admin
        # A custom field definition as used by one product type: the definition's
        # own schema fields, plus how this type uses it (required, sort order).
        # A `line_item` field is one customers fill in when buying the type's
        # products; a `product` field is the product's own.
        #
        # `id` is the definition's prefixed id (`cfdef_…`), not the join row's —
        # that is what clients send back on PATCH.
        class ProductTypeCustomFieldDefinitionSerializer < BaseSerializer
          typelize id: :string,
                   key: :string,
                   namespace: :string,
                   label: :string,
                   field_type: Spree::CustomField::FIELD_TYPE_TOKENS,
                   resource_type: [:string, comment: 'product, or line_item for a field customers fill in when buying'],
                   required: :boolean,
                   sort_order: :number

          attribute :id do |join|
            join.custom_field_definition.prefixed_id
          end

          attribute :key do |join|
            join.custom_field_definition.key
          end

          attribute :namespace do |join|
            join.custom_field_definition.namespace
          end

          attribute :label do |join|
            join.custom_field_definition.in_source_language(&:label)
          end

          attribute :field_type do |join|
            join.custom_field_definition.field_type
          end

          attribute :resource_type do |join|
            Spree::Base.polymorphic_api_type(join.custom_field_definition.resource_type)
          end

          attributes :required, :sort_order
        end
      end
    end
  end
end
