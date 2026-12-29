module Spree
  module Api
    module V3
      module Store
        # The company a customer registers, on its own or together with their account.
        class CompanyRegistrationRequestSchema < Spree::Api::V3::RequestSchema
          publishes 'CompanyRegistrationParams'

          attribute :name, :string, required: true, example: 'Nowak Tools sp. z o.o.'
          attribute :registration, :hash,
                    description: "Free-form answers from the merchant's registration form, stored on the company."
        end
      end
    end
  end
end
