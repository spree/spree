module Spree
  module CompanyInvitations
    # Turns a pending invitation into a membership. Two ways in, converging
    # here: a registration payload — run through the single customer-creation
    # workflow — or an already-authenticated customer whose account the
    # invitation binds to. Either way the membership is created with the
    # invitation's role, the acceptance stamped and the token spent.
    #
    # Registering and joining are one transaction: a refusal at any point
    # leaves no account behind. So the hooks of the customer-creation workflow
    # run inside it here, unlike on a plain registration.
    class Accept < Spree::Workflow
      hooks :validate, :after_accept

      # The membership the invitation became, for hook handlers.
      attr_reader :membership

      # @param invitation [Spree::CompanyInvitation]
      # @param customer [Object, nil] an authenticated customer accepting
      # @param customer_attributes [Hash, nil] registration payload for a new
      #   customer, as Spree::Customers::Create arguments; the account is
      #   created with the invited email whatever the payload says
      # @return [Spree::ServiceModule::Result] value is the created
      #   Spree::CompanyMembership
      def perform(invitation:, customer: nil, customer_attributes: nil)
        super

        step :ensure_acceptable
        run_hooks :validate
        step :ensure_email_unregistered if customer.nil?
        step :find_tree_root

        ApplicationRecord.transaction do
          step :lock_invitation
          step :ensure_acceptable
          step :register_customer if customer.nil?
          step :create_membership
          step :mark_accepted
          run_hooks :after_accept
        end

        step :confirm_email
        invitation.publish_event('company_invitation.accepted')
        success(membership)
      rescue ActiveRecord::RecordInvalid => e
        failure(e.record)
      end

      private

      def ensure_acceptable
        failure(invitation, :invitation_not_pending) unless invitation.pending?
        # The token names one person. Without this, anyone holding it could
        # spend it from an unrelated signed-in account and take standing over
        # the company — which authorizes buying, reading the subtree's orders
        # and revoking the other members' invitations.
        failure(invitation, :invitation_email_mismatch) unless invited_email?
        failure(invitation, :invitation_role_not_grantable) unless inviter_may_grant?
      end

      # Someone with an account accepts signed in: the token alone never acts
      # for an account that already exists.
      def ensure_email_unregistered
        return if invitation.store.customers.lookup_by_email(invitation.email).nil?

        invitation.errors.add(:email, :taken, message: I18n.t('spree.company_invitation_account_exists'))
        failure(invitation)
      end

      def find_tree_root
        @tree_root_id = invitation.company.root.id
      end

      # The invitation can be withdrawn or accepted, or the member who sent it
      # can lose their role, after the first check, so it is checked again under
      # the locks {Spree::CompanyInvitation#revoke!} and the storefront's
      # member changes take. They are held before the customer registers, so
      # nothing can change while that runs. The root is found before the
      # transaction, and a company moved since is refused, for the reasons
      # {Spree::Companies::MemberManagerGuard} gives.
      def lock_invitation
        Spree::Company.lock.find(@tree_root_id)
        invitation.lock!
        failure(invitation, :invitation_tree_changed) unless invitation.company.root.id == @tree_root_id
      end

      def register_customer
        result = Spree.customer_create_workflow.call(
          store: invitation.store,
          **(customer_attributes || {}).to_h.symbolize_keys.merge(email: invitation.email)
        )
        failure(result.value, result.error) if result.failure?

        @customer = result.value
      end

      # Someone who joined another way meanwhile keeps their role: a stale
      # invitation never changes a role set since.
      def create_membership
        @membership = invitation.company.memberships.create_with(role: invitation.role).find_or_create_by!(customer: customer)
      end

      def mark_accepted
        invitation.update!(accepted_at: Time.current, customer: customer)
      end

      # The token was emailed to the invited address, and the account has that
      # address. Someone who changed theirs since joins all the same.
      def confirm_email
        Spree.customer_confirm_email_workflow.call(customer: membership.customer, email: invitation.email)
        nil
      end

      # Compared the way the invitation stores it — normalized, since a
      # customer signed up as "Buyer@Example.com" is the same person the
      # invitation went to.
      def invited_email?
        return true if customer.nil?

        customer.email.to_s.strip.downcase == invitation.email
      end

      # A member who sent the invitation must still hold every key of its role
      # when it is accepted, or removing them would not stop it handing out
      # their old role. Staff invitations have no inviter; one whose inviter
      # was deleted is refused. Locking reads, since neither a role staff change
      # nor an edit to a role takes the tree's lock.
      def inviter_may_grant?
        return true if invitation.inviter_id.nil?
        return false if invitation.inviter.nil?

        (invitation.role.lock!.granted_keys - invitation.company.locked_permission_keys_for(invitation.inviter_id)).empty?
      end
    end
  end
end
