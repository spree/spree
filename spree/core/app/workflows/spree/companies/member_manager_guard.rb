module Spree
  module Companies
    # The storefront's rules for a member change, shared by the workflows that
    # remove a member or change their role. They run only for a storefront
    # +actor+; staff, who pass none, skip them.
    #
    # The controller authorizes the actor first, but both rules are checked
    # again here under a lock on the tree's root: a manager demoted, or two
    # managers removing each other, while a change waits must not get it
    # through.
    module MemberManagerGuard
      private

      # Locks the tree's root, then re-reads the member under it, so the keys
      # checked are the ones they hold now and not before the wait.
      def lock_company_tree
        company = membership.company
        company.class.lock.find(company.root.id)
        membership.lock!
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
