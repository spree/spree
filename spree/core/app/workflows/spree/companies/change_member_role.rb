module Spree
  module Companies
    # Gives a member another of their company's roles, publishing
    # +company_membership.updated+.
    class ChangeMemberRole < Spree::Workflow
      include MemberManagerGuard

      hooks :validate, :after_change

      # @param membership [Spree::CompanyMembership]
      # @param role [Spree::CompanyRole] one of the membership's company's roles
      # @param actor [Object, nil] the storefront member making the change, who
      #   must manage members and hold every key of the member's current and
      #   new role. A change never leaves nobody who can manage members. Nil
      #   for staff, who skip both rules.
      # @return [Spree::ServiceModule::Result] value is the membership
      def perform(membership:, role:, actor: nil)
        super

        run_hooks :validate
        step :find_tree_root if actor

        ApplicationRecord.transaction do
          if actor
            step :lock_company_tree
            step :ensure_actor_may_change
            step :ensure_manager_kept
          end
          step :change_role
          run_hooks :after_change
        end

        success(membership)
      end

      private

      def ensure_actor_may_change
        ensure_actor_holds(membership.granted_keys | role.granted_keys)
      end

      def ensure_manager_kept
        ensure_member_manager_remains(role: role)
      end

      def change_role
        failure(membership) unless membership.update(role: role)
      end
    end
  end
end
