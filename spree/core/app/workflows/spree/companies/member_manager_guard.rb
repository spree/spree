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
      TREE_LOCK_ATTEMPTS = 3

      private

      # Locks the tree's root, then re-reads the member and their company's
      # parent chain under it, so the keys checked are the ones held now. A
      # move takes the same root lock (Spree::Company#lock_moved_trees); if
      # one landed before this lock, the walk ends at another root and is
      # retried there.
      def lock_company_tree
        root_id = membership.company.root.id

        TREE_LOCK_ATTEMPTS.times do
          root = Spree::Company.lock.find(root_id)
          membership.lock!
          chain = locked_chain(root)
          if chain.last.id == root.id
            membership.association(:company).target = chain.first
            return
          end

          root_id = chain.last.id
        end

        refuse(:not_permitted, 'spree.company_member_not_permitted')
      end

      # The member's company and its ancestors up to the top, read with
      # locking reads and linked to each other, so the tree helpers walk
      # this chain and never a stale cached one.
      def locked_chain(root)
        chain = []
        id = membership.company_id

        while id && chain.length <= Spree::Company::MAX_DEPTH
          node = id == root.id ? root : Spree::Company.lock.find(id)
          chain.last&.association(:parent)&.target = node
          chain << node
          id = node.parent_id
        end

        chain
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
