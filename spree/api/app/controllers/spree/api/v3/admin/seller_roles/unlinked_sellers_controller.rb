module Spree
  module Api
    module V3
      module Admin
        module SellerRoles
          # Sellers whose role is not linked to a seller role definition, so
          # editing the definition does not reach them, and the permissions
          # linking would give each. For the Owner role these are owners from
          # before 6.2 that someone narrowed by hand.
          class UnlinkedSellersController < Admin::BaseController
            scoped_resource :sellers

            def index
              seller_role = current_store.seller_roles.find_by_prefix_id!(params[:seller_role_id])
              authorize! :show, seller_role

              render json: {
                data: seller_role.unlinked_seller_changes.map do |unlinked|
                  Spree.api.admin_seller_role_unlinked_seller_serializer.new(unlinked).to_h
                end
              }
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
