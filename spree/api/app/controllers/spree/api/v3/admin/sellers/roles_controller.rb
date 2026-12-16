module Spree
  module Api
    module V3
      module Admin
        module Sellers
          # One seller's roles: one per seller role definition, plus any a
          # developer made for this seller alone. What the role picker on the
          # seller's page offers.
          class RolesController < Admin::BaseController
            scoped_resource :sellers

            def index
              seller = current_store.sellers.find_by_prefix_id!(params[:seller_id])
              authorize! :show, seller
              # The owner row is created on first use; without it a seller
              # nobody was invited to yet would offer no Owner role.
              seller.default_user_role

              roles = seller.roles.includes(:seller_role, :role_users).to_a.
                      sort_by { |role| [role.owner? ? 0 : 1, role.name.downcase] }

              render json: { data: roles.map { |role| Spree.api.admin_role_serializer.new(role).to_h } }
            end

            protected

            def read_actions
              %w[index]
            end
          end
        end
      end
    end
  end
end
