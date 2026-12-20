module Spree
  module Companies
    # The storefront's rules for a member change, shared by the workflows that
    # remove a member or change their role. They run only for a storefront
    # +actor+; staff, who pass none, skip them.
    #
    # The controller authorizes the actor first, but both rules are checked
    # again here under a lock on the tree's root: a manager demoted, or two
    # managers removing each other, or a division moved to another parent,
    # while a change waits must not get it through.
    module MemberManagerGuard
      private

      # Run before the transaction: finding the root reads the tree without
      # locks, and under MySQL the transaction's first such read fixes what
      # every later one sees.
      def find_tree_root
        @tree_root_id = membership.company.root.id
      end

      # Locks the tree's root, then re-reads the member and their company's
      # parent chain under it, so the keys checked are the ones held now. A
      # move takes the same lock (Spree::Company#lock_moved_trees). If one
      # landed before it, the change is refused rather than retried, since
      # locking the new root while holding the old one could deadlock.
      def lock_company_tree
        Spree::Company.lock.find(@tree_root_id)
        membership.lock!
        return if membership.company.root.id == @tree_root_id

        refuse(:tree_changed, 'spree.company_member_tree_changed')
      end

      # The actor manages the company's members and holds every key in
      # +keys+. A locking read, so MySQL's repeatable read sees a demotion
      # committed while this change waited.
      def ensure_actor_holds(keys)
        held = Spree::CompanyMembership.
               where(customer_id: actor.id, company_id: membership.company.self_and_ancestors.map(&:id)).
               preload(:role).
               lock.
               flat_map(&:granted_keys)
        return if held.include?(Spree::Company::MANAGE_MEMBERS_KEY) && (keys - held).empty?

        refuse(:not_permitted, 'spree.company_member_not_permitted')
      end

      # Someone who can manage the company's members remains once the member
      # holds +role+, or is gone when +role+ is nil.
      def ensure_member_manager_remains(role: nil)
        return if membership.company.keeps_member_manager?(membership, role: role)

        refuse(:last_manager, 'spree.company_member_last_manager')
      end

      def refuse(type, message_key)
        membership.errors.add(:base, type, message: I18n.t(message_key))
        failure(membership)
      end
    end
  end
end
