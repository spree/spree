module Spree
  module Companies
    # Removes a member from a company node, publishing
    # +company_membership.deleted+.
    class RemoveMember < Spree::Workflow
      include MemberManagerGuard

      hooks :validate, :after_remove

      # @param membership [Spree::CompanyMembership]
      # @param actor [Object, nil] the storefront member removing them, who
      #   may always leave and may remove others while they manage members
      #   and hold every key the member holds. A removal never leaves nobody
      #   who can manage members. Nil for staff, who skip both rules.
      # @return [Spree::ServiceModule::Result] value is the membership
      def perform(membership:, actor: nil)
        super

        run_hooks :validate
        step :find_tree_root if actor

        ApplicationRecord.transaction do
          if actor
            step :lock_company_tree
            step :ensure_actor_may_remove
            step :ensure_member_manager_remains
          end
          step :remove_membership
          run_hooks :after_remove
        end

        success(membership)
      end

      private

      def ensure_actor_may_remove
        return if membership.customer_id == actor.id

        ensure_actor_holds(membership.granted_keys)
      end

      def remove_membership
        failure(membership) unless membership.destroy
      end
    end
  end
end
