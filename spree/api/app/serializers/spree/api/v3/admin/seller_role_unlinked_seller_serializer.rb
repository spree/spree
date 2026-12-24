module Spree
  module Api
    module V3
      module Admin
        # A seller whose role is not linked to a seller role definition, and
        # the permissions its members would gain by linking it.
        class SellerRoleUnlinkedSellerSerializer < V3::BaseSerializer
          typelize id: :string, name: :string
          typelize gained_permissions: [:string, multi: true]

          attribute(:id) { |unlinked| unlinked.seller.prefixed_id }
          attribute(:name) { |unlinked| unlinked.seller.name }
          attributes :gained_permissions
        end
      end
    end
  end
end
