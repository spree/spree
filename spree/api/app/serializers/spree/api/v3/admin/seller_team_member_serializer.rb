module Spree
  module Api
    module V3
      module Admin
        # A person who runs one of the marketplace's sellers.
        #
        # Deliberately not `AdminUserSerializer`: its `roles` attribute keeps
        # only the roles held on the current *store*, and a seller's team hold
        # theirs on the seller — so every member would read as having none.
        class SellerTeamMemberSerializer < V3::BaseSerializer
          typelize email: :string,
                   first_name: [:string, nullable: true],
                   last_name: [:string, nullable: true],
                   full_name: [:string, nullable: true],
                   avatar_url: [:string, nullable: true]

          attributes :email, :first_name, :last_name, :full_name,
                     created_at: :iso8601, updated_at: :iso8601

          typelize({ id: [:string, comment: 'Role ID'], name: [:string, comment: 'Role name, e.g. Owner'] },
                   multi: true, comment: 'Roles held on this seller')
          attribute :roles do |user, params|
            user.spree_roles_on(params[:seller]).map { |role| { id: role.prefixed_id, name: role.name } }
          end

          attribute :avatar_url do |user|
            image_url_for(user.avatar)
          end
        end
      end
    end
  end
end
