module Spree
  module Api
    module V3
      module Store
        # What a customer says about themselves, whether registering, accepting
        # a company invitation or editing their profile. Not published on its own.
        class CustomerFieldsRequestSchema < Spree::Api::V3::RequestSchema
          attribute :first_name, :string, example: 'John'
          attribute :last_name, :string, example: 'Doe'
          attribute :phone, :string, example: '+1 555 123 4567'
          attribute :accepts_email_marketing, :boolean
          attribute :metadata, :hash, description: 'Write-only key-value metadata.'
          attribute :custom_fields, :array, of: Spree::Api::V3::Store::CustomFieldValueRequestSchema, description: <<~TEXT.squish
            Values for the customer fields shoppers fill in, listed by `GET /store/custom_field_definitions?q[resource_type_eq]=customer`.
            Each is checked against its field's rules; an unknown key is refused, and a required field cannot be left out
            at registration or blanked later. Fields not named keep their values.
          TEXT
        end
      end
    end
  end
end
