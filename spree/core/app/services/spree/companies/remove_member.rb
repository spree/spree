module Spree
  module Companies
    # Removes a member from a company node, publishing
    # +company_membership.deleted+.
    class RemoveMember
      prepend Spree::ServiceModule::Base

      # @param membership [Spree::CompanyMembership]
      # @param keep_manager [Boolean] refuse when it would leave nobody who can
      #   manage the company's members — the storefront's rule; staff are
      #   exempt
      # @return [Spree::ServiceModule::Result] value is the membership
      def call(membership:, keep_manager: false)
        remove = -> { membership.destroy }
        done = keep_manager ? membership.company.keeping_member_manager(membership, &remove) : remove.call
        done ? success(membership) : failure(membership)
      end
    end
  end
end
