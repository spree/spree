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
          rate_limit to: Spree::Api::Config[:rate_limit_register], within: Spree::Api::Config[:rate_limit_window].seconds, store: Rails.cache, only: :create, with: -> { render_rate_limited(limit: Spree::Api::Config[:rate_limit_register]) }

          request_params 'RegisterCompanyParams', action: :create do |body|
            body.attribute :name, :string, required: true, example: 'Nowak Tools sp. z o.o.'
            body.attribute :registration, :hash,
              description: "Free-form answers from the merchant's registration form, stored on the company."
          end

          request_params 'UpdateCompanyParams', action: :update do |body|
            body.attribute :name, :string, example: 'Acme Industrial Group'
          end

          # PATCH /api/v3/store/companies/:id
          def update
            if @resource.update(permitted_params)
              render json: serialize_resource(@resource)
            else
              render_validation_error(@resource.errors)
            end
          end

          protected

          def authorize_resource!(resource = @resource, action = action_name.to_sym)
            action == :show ? authorize_storefront_read!(resource) : authorize_storefront_write!(resource)
          end

          def collection_includes
            [:parent]
          end

          def model_class
            Spree::Company
          end

          # POST founds a root company plus the caller's membership — the
          # B2B front door, open to an existing retail customer and
          # rate-limited like customer registration
          # (docs/plans/6.1-b2b-company-self-registration.md).
          def create_workflow
            Spree.company_register_workflow
          end

          def create_workflow_arguments
            {
              store: current_store,
              customer: current_user,
              name: permitted_params[:name],
              registration: registration_answers
            }
          end

          # The declared :hash type shapes the generated schema and the
          # permitted list; it does not stop a caller sending a scalar or an
          # array under the key, and this path reads the raw params. Anything
          # that is not a hash carries no answers.
          def registration_answers
            case (value = params[:registration])
            when ActionController::Parameters then value.to_unsafe_h
            when Hash then value
            end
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
