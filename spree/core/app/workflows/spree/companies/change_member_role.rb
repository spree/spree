module Spree
  module Companies
    # Gives a member another of their company's roles, publishing
    # +company_membership.updated+.
    class ChangeMemberRole < Spree::Workflow
      include MemberManagerGuard

      hooks :validate, :after_change

      # @param membership [Spree::CompanyMembership]
      # @param role [Spree::CompanyRole] one of the membership's company's roles
      # @param keep_manager [Boolean] refuse when it would leave nobody who can
      #   manage the company's members — the storefront's rule; staff are
      #   exempt
      # @return [Spree::ServiceModule::Result] value is the membership
      def perform(membership:, role:, keep_manager: false)
        super

        run_hooks :validate

        ApplicationRecord.transaction do
          step :ensure_member_manager_remains if keep_manager
          step :change_role
          run_hooks :after_change
        end

        success(membership)
      end

      private

      def ensure_member_manager_remains
        guard_member_manager(role: role)
      end

      def change_role
        failure(membership) unless membership.update(role: role)
      end
    end
  end
end
