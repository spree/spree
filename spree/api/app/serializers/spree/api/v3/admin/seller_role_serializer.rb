module Spree
  module Api
    module V3
      module Admin
        # A role the marketplace defines for its sellers' teams. Each seller
        # holds its own copy, which reads everything from this one.
        class SellerRoleSerializer < V3::BaseSerializer
          typelize name: :string, description: 'string | null', all_permissions: :boolean, owner: :boolean,
                   unlinked_sellers_count: :number
          typelize permissions: [:string, multi: true]

          attributes :name, :description, :all_permissions, :owner, created_at: :iso8601, updated_at: :iso8601

          attribute :permissions, &:displayed_permissions

          # Owners not linked to the Owner role yet, which editing it does not
          # reach. Only the Owner role can have them.
          attribute :unlinked_sellers_count do |seller_role|
            seller_role.owner? ? seller_role.unlinked_sellers.count : 0
          end
        end
      end
    end
  end
end
