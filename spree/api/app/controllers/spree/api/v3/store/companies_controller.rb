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
          include Spree::Api::V3::Store::CompanyRegistration

          prepend_before_action :require_authentication!
          rate_limit to: Spree::Api::Config[:rate_limit_register],
                     within: Spree::Api::Config[:rate_limit_window].seconds,
                     store: Rails.cache,
                     only: :create,
                     by: :client_ip,
                     with: -> { render_rate_limited(limit: Spree::Api::Config[:rate_limit_register]) }
          rate_limit_per_server_key 'register', only: :create

          request_params 'RegisterCompanyParams', action: :create do |body|
            body.include_attributes Spree::Api::V3::Store::CompanyRegistrationRequestSchema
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
            # Any signed-in customer may register a company, so there is no
            # company yet to hold a permission on.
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
            { store: current_store, customer: current_user, **company_registration(params) }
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
