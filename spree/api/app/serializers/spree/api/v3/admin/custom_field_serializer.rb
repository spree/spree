module Spree
  module Api
    module V3
      module Admin
        # Admin API Custom Field Serializer
        # Full custom field data including admin-only fields
        class CustomFieldSerializer < V3::CustomFieldSerializer
          typelize storefront_visible: :boolean,
                   custom_field_definition_id: :string

          attributes created_at: :iso8601, updated_at: :iso8601

          # The Admin API reads what it writes: the default-language text,
          # whatever language the request is in. Translations are read from
          # the translations of the record the field is on.
          attribute :label do |custom_field|
            custom_field.in_source_language(&:label)
          end

          attribute :value do |custom_field|
            custom_field.in_source_language(&:serialize_value)
          end

          attribute :display_value do |custom_field|
            custom_field.in_source_language(&:display_value)
          end

          attribute :storefront_visible do |custom_field|
            custom_field.custom_field_definition.storefront_visible
          end

          attribute :custom_field_definition_id do |custom_field|
            custom_field.custom_field_definition.prefixed_id
          end
        end
      end
    end
  end
end
