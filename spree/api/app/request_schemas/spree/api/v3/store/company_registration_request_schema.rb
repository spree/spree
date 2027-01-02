module Spree
  module Api
    module V3
      module Store
        # What someone says about the company they register, whether signed in
        # or while creating their account.
        class CompanyRegistrationRequestSchema < Spree::Api::V3::RequestSchema
          publishes 'CompanyRegistrationParams'

          attribute :name, :string, required: true, example: 'Nowak Tools sp. z o.o.'
          attribute :registration, :hash,
                    description: "Free-form answers from the merchant's registration form, stored on the company."
          attribute :custom_fields, :array, of: Spree::Api::V3::Store::CustomFieldValueRequestSchema, description: <<~TEXT.squish
            Values for the company fields shoppers fill in, listed by `GET /store/custom_field_definitions?q[resource_type_eq]=company`.
            Each is checked against its field's rules; an unknown key is refused, and a required field cannot be left out.
          TEXT
          attribute :tax_identifiers, :array, of: Spree::Api::V3::TaxIdentifierRequestSchema, description: <<~TEXT.squish
            The company's tax numbers, one per kind. The kinds to offer are listed by `GET /store/tax_identifier_kinds`.
            A number its kind does not allow refuses the whole registration.
          TEXT
        end
      end
    end
  end
end
