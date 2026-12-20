module Spree
  module Companies
    # Removes a member from a company node, publishing
    # +company_membership.deleted+.
    class RemoveMember < Spree::Workflow
      include MemberManagerGuard

      hooks :validate, :after_remove

      # @param membership [Spree::CompanyMembership]
      # @param keep_manager [Boolean] refuse when it would leave nobody who can
      #   manage the company's members — the storefront's rule; staff are
      #   exempt
      # @return [Spree::ServiceModule::Result] value is the membership
      def perform(membership:, keep_manager: false)
        super

        run_hooks :validate

        ApplicationRecord.transaction do
          step :ensure_member_manager_remains if keep_manager
          step :remove_membership
          run_hooks :after_remove
        end

        success(membership)
      end

      private

      def ensure_member_manager_remains
        guard_member_manager
      end

      def remove_membership
        failure(membership) unless membership.destroy
      end
    end
  end
end
