module Spree
  module Api
    module V3
      module Store
        module Companies
          # The roles a member manager may give on one node, read only: open
          # source has no role management (docs/plans/6.2-company-member-roles.md).
          class RolesController < BaseController
            before_action -> { require_permission!('write_company_members') }
            before_action -> { @parent.seed_roles }, only: :index

            protected

            def model_class
              Spree::CompanyRole
            end

            def serializer_class
              Spree.api.company_role_serializer
            end

            def scope
              storefront_access_policy.grantable_roles(@parent)
            end
          end
        end
      end
    end
  end
end
