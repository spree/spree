module Spree
  module Api
    module V3
      module Store
        # A company node, self-served by its members. The list holds every
        # node the caller has standing over, divisions below their own
        # companies included; reading and editing one needs the profile keys
        # of their company role, through the storefront access policy
        # (docs/plans/6.2-company-member-roles.md).
        class CompaniesController < ResourceController
          prepend_before_action :require_authentication!
          rate_limit to: Spree::Api::Config[:rate_limit_register],
                     within: Spree::Api::Config[:rate_limit_window].seconds,
                     store: Rails.cache,
                     only: :create,
                     by: :client_ip,
                     with: -> { render_rate_limited(limit: Spree::Api::Config[:rate_limit_register]) }
          rate_limit_per_server_key 'register', only: :create

          request_params 'RegisterCompanyParams', action: :create do |body|
            body.attribute :name, :string, required: true, example: 'Nowak Tools sp. z o.o.'
            body.attribute :registration, :hash,
                           description: "Free-form answers from the merchant's registration form, stored on the company."
            body.attribute :custom_fields, :array, of: Spree::Api::V3::Store::CustomFieldValueRequestSchema, description: <<~TEXT.squish
              Values for the company fields shoppers fill in, listed by `GET /store/custom_field_definitions?q[resource_type_eq]=company`.
              Each is checked against its field's rules; an unknown key is refused, and a required field cannot be left out.
            TEXT
          end

          request_params 'UpdateCompanyParams', action: :update do |body|
            body.attribute :name, :string, example: 'Acme Industrial Group'
            body.attribute :custom_fields, :array, of: Spree::Api::V3::Store::CustomFieldValueRequestSchema, description: <<~TEXT.squish
              Values for the company fields shoppers fill in, listed by `GET /store/custom_field_definitions?q[resource_type_eq]=company`.
              Each is checked against its field's rules; an unknown key is refused, and a required field cannot be blanked.
              Fields not named keep their values.
            TEXT
          end

          # PATCH /api/v3/store/companies/:id
          def update
            @resource.storefront_custom_field_values = permitted_params[:custom_fields] if permitted_params.key?(:custom_fields)

            if @resource.update(permitted_params.except(:custom_fields))
              render json: serialize_resource(@resource)
            else
              render_validation_error(@resource.errors)
            end
          end

          protected

          def authorize_resource!(resource = @resource, action = action_name.to_sym)
            # There is no company yet to hold a permission on. Whether the
            # store takes registrations is the workflow's to answer.
            return if action == :create

            action == :show ? authorize_storefront_read!(resource) : authorize_storefront_write!(resource)
          end

          def collection_includes
            [:parent]
          end

          def model_class
            Spree::Company
          end

          def create_workflow
            Spree.company_register_workflow
          end

          def create_workflow_arguments
            {
              store: current_store,
              customer: current_user,
              name: permitted_params[:name],
              registration: registration_answers,
              # Always a list, so a registration that names no fields is still
              # refused when the store requires one.
              custom_fields: permitted_params[:custom_fields] || []
            }
          end

          # A closed registration is about the store, not about what was sent,
          # so it has a code of its own and is no validation error.
          def render_result_error(result, **)
            errors = result.error.value
            return super unless errors.is_a?(ActiveModel::Errors) && errors.of_kind?(:base, :company_registration_disabled)

            render_error(code: ERROR_CODES[:company_registration_disabled], message: result.error.to_s, status: :forbidden)
          end

          # The declared :hash type shapes the generated schema and the
          # permitted list; it does not stop a caller sending a scalar or an
          # array under the key, and this path reads the raw params. Anything
          # else passes through for the workflow to refuse.
          def registration_answers
            value = params[:registration]
            value.is_a?(ActionController::Parameters) ? value.to_unsafe_h : value
          end

          def serializer_class
            Spree.api.company_serializer
          end

          # The nodes the caller has standing over — a node outside it is a
          # 404, never a readable record.
          def scope
            storefront_access_policy.scope(current_store.companies)
          end

          def permitted_params
            params.permit(*declared_permitted_attributes)
          end
        end
      end
    end
  end
end
