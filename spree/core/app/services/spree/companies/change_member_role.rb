module Spree
  module Companies
    # Gives a member another of their company's roles, publishing
    # +company_membership.updated+.
    class ChangeMemberRole
      prepend Spree::ServiceModule::Base

      # @param membership [Spree::CompanyMembership]
      # @param role [Spree::CompanyRole] one of the membership's company's roles
      # @param keep_manager [Boolean] refuse when it would leave nobody who can
      #   manage the company's members — the storefront's rule; staff are
      #   exempt
      # @return [Spree::ServiceModule::Result] value is the membership
      def call(membership:, role:, keep_manager: false)
        change = -> { membership.update(role: role) }
        done = keep_manager ? membership.company.keeping_member_manager(membership, role: role, &change) : change.call
        done ? success(membership) : failure(membership)
      end
    end
  end
end
