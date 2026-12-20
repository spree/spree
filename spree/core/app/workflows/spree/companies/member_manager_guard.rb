module Spree
  module Companies
    # The storefront's rule for member changes: someone who can manage the
    # company's members must remain. Shared by the workflows that remove a
    # member or change their role; staff callers skip it.
    module MemberManagerGuard
      private

      # Locks the tree's root first, so two managers removing each other at
      # once cannot both pass the check. The check's own read locks too, so
      # under MySQL's repeatable read it sees what the other committed.
      #
      # @param role [Spree::CompanyRole, nil] the role the member changes to;
      #   nil for a removal
      def guard_member_manager(role: nil)
        company = membership.company
        company.class.lock.find(company.root.id)
        return if company.keeps_member_manager?(membership, role: role)

        membership.errors.add(:base, :last_manager, message: I18n.t('spree.company_member_last_manager'))
        failure(membership)
      end
    end
  end
end
