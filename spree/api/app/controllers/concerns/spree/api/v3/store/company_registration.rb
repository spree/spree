module Spree
  module Api
    module V3
      module Store
        # Reads the company a customer registers from a request body.
        module CompanyRegistration
          extend ActiveSupport::Concern

          private

          # The declared :hash type shapes the generated schema; it does not
          # stop a caller sending a scalar or an array under `registration`,
          # or in place of the whole company. Those pass through for the
          # workflow to refuse.
          #
          # @param body [ActionController::Parameters, Object]
          # @return [Hash] arguments for Spree::Companies::Register
          def company_registration(body)
            return { name: nil } unless body.is_a?(ActionController::Parameters)

            answers = body[:registration]
            {
              name: body.permit(:name)[:name],
              registration: answers.is_a?(ActionController::Parameters) ? answers.to_unsafe_h : answers
            }
          end
        end
      end
    end
  end
end
