module Spree
  module Api
    module V3
      # One of a company's member roles. Clients gate on keys, never on the
      # name.
      class CompanyRoleSerializer < BaseSerializer
        typelize name: :string, permissions: [:string, multi: true]

        # +permissions+ is the role's own list, before write implies read.
        attributes :name, :permissions
      end
    end
  end
end
