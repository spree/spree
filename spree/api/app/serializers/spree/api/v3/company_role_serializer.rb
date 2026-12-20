module Spree
  module Api
    module V3
      # One of a company's member roles. Clients gate on keys, never on the
      # name; the name of a built-in role is only for choosing a label.
      class CompanyRoleSerializer < BaseSerializer
        typelize name: :string, built_in: :boolean, permissions: [:string, multi: true]

        attributes :name

        attribute :built_in, &:built_in?

        # The keys the role is defined by, before write implies read.
        attribute :permissions, &:permission_keys
      end
    end
  end
end
