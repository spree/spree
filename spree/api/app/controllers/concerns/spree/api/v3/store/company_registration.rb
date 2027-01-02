module Spree
  module Api
    module V3
      module Store
        # What the endpoints that register a company share: the body as
        # Spree::Companies::Register arguments, and how a refusal reads.
        module CompanyRegistration
          extend ActiveSupport::Concern

          private

          # @param permitted [ActionController::Parameters] the permitted company
          # @param raw [ActionController::Parameters] the company as it was sent
          # @return [Hash]
          def company_registration_arguments(permitted, raw:)
            {
              name: permitted[:name],
              registration: registration_answers(raw[:registration]),
              # Always a list, so a registration that names no fields is still
              # refused when the store requires one.
              custom_fields: permitted[:custom_fields] || [],
              tax_identifiers: tax_identifier_list(permitted[:tax_identifiers])
            }
          end

          # A form post sends a list as a hash of numbered entries. A lone
          # entry sent without its list counts as a list of one.
          def tax_identifier_list(entries)
            return entries unless entries.is_a?(ActionController::Parameters)

            entries.values.all?(ActionController::Parameters) ? entries.values : [entries]
          end

          # The declared :hash type shapes the generated schema and the
          # permitted list; it does not stop a caller sending a scalar or an
          # array under the key, and this path reads the raw params. Anything
          # else passes through for the workflow to refuse.
          def registration_answers(value)
            value.is_a?(ActionController::Parameters) ? value.to_unsafe_h : value
          end

          # A closed registration is about the store, not about what was sent,
          # so it has a code of its own and is no validation error.
          def render_result_error(result, **)
            errors = result.error.value
            return super unless errors.is_a?(ActiveModel::Errors) && errors.of_kind?(:base, :company_registration_disabled)

            render_error(code: ErrorHandler::ERROR_CODES[:company_registration_disabled], message: result.error.to_s, status: :forbidden)
          end
        end
      end
    end
  end
end
