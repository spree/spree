module Spree
  module Invitations
    # Turns an invitation into access: the invitee gains the role they were
    # invited to, and the invitation is marked accepted.
    #
    # The expiry and invitee checks were state-scoped validations on the old
    # machine, which meant an expired invitation became a record that refused
    # to save. As guards they refuse the acceptance itself, so the invitation
    # is left untouched and still pending.
    class Accept < Spree::Workflow
      hooks :validate, :after_accept

      # @param invitation [Spree::Invitation]
      # @return [Spree::ServiceModule::Result] value is the invitation
      def perform(invitation:)
        super

        step :ensure_acceptable
        run_hooks :validate

        ApplicationRecord.transaction do
          step :lock_resource
          step :lock_invitation
          step :ensure_not_a_member
          step :grant_role
          step :mark_accepted
          run_hooks :after_accept
        end

        invitation.publish_event('invitation.accepted')
        success(invitation)
      end

      private

      def ensure_acceptable
        failure(invitation, :invitation_already_accepted) if invitation.accepted?
        failure(invitation, :invitation_expired) if invitation.expired?
        failure(invitation, :invitation_invitee_missing) if invitation.invitee.blank?
      end

      # Re-read under a row lock: a removal from staff revokes the invitation
      # in its own transaction, and an acceptance racing it must not grant the
      # role back once that has committed.
      def lock_invitation
        current = Spree::Invitation.lock.find_by(id: invitation.id)
        failure(invitation, :invitation_not_acceptable) unless still_acceptable?(current)
      end

      # A resend that committed after the caller loaded the invitation rotated
      # its token, so the link the caller presented no longer works.
      def still_acceptable?(current)
        current.present? && !current.accepted? && current.token == invitation.token
      end

      # Before the invitation, in the order removing a member takes them. A
      # second acceptance for the same person waits here for the first one's
      # member, so two invitations with different roles cannot both add theirs.
      def lock_resource
        invitation.resource.lock!
      end

      # A locking read: on MySQL a plain one reads the snapshot from before
      # the resource lock, which misses a member added while this waited.
      def ensure_not_a_member
        member = invitation.resource.role_users.where(user: invitation.invitee).lock.exists?
        failure(invitation, :invitation_invitee_already_member) if member
      end

      def grant_role
        invitation.role_user = invitation.resource.add_user(invitation.invitee, invitation.role)
      end

      # One write where the machine did three: the transition, the role_user
      # link and the accepted_at stamp were each their own save.
      def mark_accepted
        failure(invitation) unless invitation.update(status: 'accepted', accepted_at: Time.current)
      end
    end
  end
end
