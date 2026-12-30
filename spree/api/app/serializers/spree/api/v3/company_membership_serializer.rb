module Spree
  module Api
    module V3
      # A person with standing over a company node, as the storefront
      # self-service surface lists them, with the company role they hold.
      class CompanyMembershipSerializer < BaseSerializer
        typelize company_id: :string, customer_id: :string, role_id: :string,
                 email: [:string, nullable: true],
                 full_name: [:string, nullable: true, comment: "The member's name. Null when their account has none."]

        # Both associations are required, so these are never null and the
        # types above say so.
        attribute :company_id do |membership|
          membership.company.prefixed_id
        end

        attribute :customer_id do |membership|
          membership.customer.prefixed_id
        end

        prefixed_id_attributes :role

        # Lists members by who they are without a customer request per row.
        attribute :email do |membership|
          membership.customer.email
        end

        attribute :full_name do |membership|
          membership.customer.full_name.presence
        end

        one :role, resource: proc { Spree.api.company_role_serializer }
        one :company, resource: proc { Spree.api.company_serializer }, if: proc { expand?('company') }
      end
    end
  end
end
