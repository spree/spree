module Spree
  module Api
    module V3
      module Admin
        module Companies
          # A company's member roles, read only: open source has no role
          # management (docs/plans/6.2-company-member-roles.md).
          class RolesController < BaseController
            before_action :authorize_parent_access!
            before_action -> { @parent.seed_roles }, only: :index

            protected

            def model_class
              Spree::CompanyRole
            end

            def serializer_class
              Spree.api.admin_company_role_serializer
            end

            def scope
              @parent.roles
            end
          end
        end
      end
    end
  end
end
