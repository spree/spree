module Spree
  module Api
    module V3
      module Seller
        class RequirementCustomFieldSerializer
          include Alba::Resource
          include Typelizer::DSL

          typelize id: :string, key: :string, label: :string,
                   field_type: Spree::CustomField::FIELD_TYPE_TOKENS,
                   validations: :CustomFieldValidations,
                   value: :any

          attribute :id do |pair|
            pair[:definition].prefixed_id
          end

          attribute :key do |pair|
            pair[:definition].full_key
          end

          attribute :label do |pair|
            pair[:definition].label
          end

          attribute :field_type do |pair|
            pair[:definition].field_type
          end

          # What the panel needs to render the field's own input: its choices,
          # its bounds and whether it must be filled in.
          one :validations, source: proc { self[:definition] }, resource: proc { Spree.api.seller_custom_field_validations_serializer }

          # The default-language value, the one the seller's own write sets.
          attribute :value do |pair|
            pair[:custom_field]&.in_source_language(&:serialize_value)
          end
        end
      end
    end
  end
end
