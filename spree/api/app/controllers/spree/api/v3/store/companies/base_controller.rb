module Spree
  module Api
    module V3
      module Store
        module Companies
          # Anything a member manages under a company node. The parent is
          # resolved through the caller's standing, so a node they may not act
          # for is a 404 rather than a readable record.
          class BaseController < ResourceController
            prepend_before_action :require_authentication!

            # Requires the scope's read key to list and its write key for
            # everything else.
            #
            # @param scope [Symbol] a company permission scope, e.g. :company_addresses
            def self.company_permission(scope)
              before_action -> { require_permission!("read_#{scope}") }, only: :index
              before_action -> { require_permission!("write_#{scope}") }, except: :index
            end

            protected

            # A key from the caller's company role on the parent node, for
            # actions the parent lookup alone does not authorize.
            #
            # @raise [Spree::Storefront::AccessDenied]
            def require_permission!(key)
              raise Spree::Storefront::AccessDenied unless storefront_access_policy.permitted?(key, on: @parent)
            end

            def set_parent
              @parent = @company = find_company
            end

            def find_company
              storefront_access_policy.
                scope(current_store.companies).
                find_by_prefix_id!(params[:company_id])
            end
          end
        end
      end
    end
  end
end
